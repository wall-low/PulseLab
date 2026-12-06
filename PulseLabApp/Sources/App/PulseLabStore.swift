import Foundation
import Observation
import PulseLabCore
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor
@Observable
public final class PulseLabStore {
    public let repository: PulseLabRepository
    public let databasePath: String
    public private(set) var syncManager: PeerSyncManager!
    #if os(iOS)
    private var watchReceiver: WatchConnectivityReceiver?
    #endif

    public var workouts: [Workout] = []
    public var dailyPerformance: [DailyPerformance] = []
    public var dailyBiometrics: [DailyBiometrics] = []
    public var profile: AthleteProfile = AthleteProfile()
    public var weatherByWorkoutID: [UUID: WorkoutWeather] = [:]
    public var todayGlideForecast: GlideForecast?
    public var isLoadingForecast: Bool = false

    public var discoveredPeers: [DiscoveredPeer] = []
    public var syncState: PeerSyncState = .idle
    public var statusMessage: String?
    public var isBusy: Bool = false

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PulseLab", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("pulselab.sqlite").path
        self.databasePath = dbPath

        do {
            let repo = try PulseLabRepository(path: dbPath)
            self.repository = repo
        } catch {
            fatalError("Failed to open PulseLab database: \(error)")
        }

        let deviceName: String = {
            #if os(macOS)
            return Host.current().localizedName ?? "Mac"
            #elseif os(iOS)
            return UIDevice.current.name
            #else
            return "PulseLab"
            #endif
        }()

        let manager = PeerSyncManager(repository: repository, deviceName: deviceName)
        manager.onPeersChanged = { [weak self] peers in
            Task { @MainActor in
                self?.discoveredPeers = peers
            }
        }
        manager.onStateChanged = { [weak self] state in
            Task { @MainActor in
                self?.syncState = state
            }
        }
        manager.onDataSynced = { [weak self] in
            Task { @MainActor in
                self?.reloadAll()
                self?.statusMessage = "Данные синхронизированы"
            }
        }
        self.syncManager = manager

        // На первом запуске на Mac, если база пустая, загружаем 30-дневный демо-набор, чтобы сразу видеть графики
        #if os(macOS)
        try? DemoDataSeeder.seedIfEmpty(repository: repository)
        #elseif os(iOS)
        let receiver = WatchConnectivityReceiver(repository: repository)
        receiver.onWorkoutMetadataReceived = { [weak self] in
            Task { @MainActor in
                self?.reloadAll()
                self?.statusMessage = "Получены данные техники с Apple Watch"
            }
        }
        receiver.onError = { [weak self] msg in
            Task { @MainActor in
                self?.statusMessage = msg
            }
        }
        self.watchReceiver = receiver
        #endif

        reloadAll()
        manager.start()
    }

    public func reloadAll() {
        workouts = (try? repository.fetchWorkouts(limit: 500)) ?? []
        dailyPerformance = ((try? repository.fetchDailyPerformance(limitDays: 120)) ?? []).reversed()
        dailyBiometrics = ((try? repository.fetchDailyBiometrics(limitDays: 120)) ?? []).reversed()
        profile = (try? repository.fetchAthleteProfile()) ?? AthleteProfile()
        weatherByWorkoutID = (try? repository.fetchAllWorkoutWeather()) ?? [:]
    }

    public func weather(for workoutID: UUID) -> WorkoutWeather? {
        weatherByWorkoutID[workoutID]
    }

    public func personalWeatherImpact() -> [WeatherBucketStats] {
        var skiMap: [UUID: SkiMetrics] = [:]
        for w in workouts where w.sportType.isSki {
            if let m = skiMetrics(for: w.id) {
                skiMap[w.id] = m
            }
        }
        return SkiWeatherEngine.analyzePersonalWeatherImpact(
            workouts: workouts,
            skiMetricsByID: skiMap,
            weatherByID: weatherByWorkoutID
        )
    }

    /// Загружает прогноз скольжения на сегодня по координатам последней лыжной трассы (или дефолтным).
    public func refreshTodayGlideForecast() async {
        isLoadingForecast = true
        defer { isLoadingForecast = false }

        var lat = 55.8200
        var lon = 37.4500
        if let lastSki = workouts.first(where: { $0.sportType.isSki }),
           let pt = track(for: lastSki.id)?.gpsPoints.first {
            lat = pt.latitude
            lon = pt.longitude
        }

        do {
            let forecast = try await OpenMeteoWeatherService.fetchTodayGlideForecast(latitude: lat, longitude: lon)
            self.todayGlideForecast = forecast
        } catch {
            self.statusMessage = "Не удалось загрузить прогноз погоды: \(error.localizedDescription)"
        }
    }

    /// Загружает историческую погоду для конкретной лыжной тренировки по её GPS-треку.
    public func fetchWeatherForWorkout(_ workout: Workout) async {
        guard let pt = track(for: workout.id)?.gpsPoints.first else {
            statusMessage = "У тренировки нет GPS-точек для определения места"
            return
        }
        do {
            let weather = try await OpenMeteoWeatherService.fetchWorkoutWeather(
                workoutID: workout.id,
                latitude: pt.latitude,
                longitude: pt.longitude,
                date: workout.startDate
            )
            try repository.saveWorkoutWeather(weather)
            var copy = workout
            if copy.temperatureCelsius == nil { copy.temperatureCelsius = weather.temperatureC }
            try repository.upsertWorkout(copy)
            reloadAll()
            statusMessage = "Погода загружена (\(String(format: "%+.1f °C", weather.temperatureC)))"
        } catch {
            statusMessage = "Ошибка загрузки погоды: \(error.localizedDescription)"
        }
    }

    public func saveProfile() {
        profile.updatedAt = Date()
        do {
            try repository.saveAthleteProfile(profile)
            for w in workouts {
                try AnalysisOrchestrator.analyzeWorkout(id: w.id, repository: repository)
            }
            try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository)
            reloadAll()
            statusMessage = "Профиль сохранён и метрики пересчитаны"
        } catch {
            statusMessage = "Ошибка: \(error.localizedDescription)"
        }
    }

    public func updateWorkoutMetadata(_ workout: Workout) {
        var copy = workout
        let now = Date()
        copy.updatedAt = now
        copy.userUpdatedAt = now
        do {
            try repository.upsertWorkout(copy)
            reloadAll()
        } catch {
            statusMessage = "Ошибка сохранения: \(error.localizedDescription)"
        }
    }

    public func loadDemoData() {
        isBusy = true
        defer { isBusy = false }
        do {
            try DemoDataSeeder.seed(repository: repository)
            reloadAll()
            statusMessage = "Демо-данные за 30 дней загружены"
        } catch {
            statusMessage = "Ошибка: \(error.localizedDescription)"
        }
    }

    public func skiMetrics(for workoutID: UUID) -> SkiMetrics? {
        try? repository.fetchSkiMetrics(workoutID: workoutID)
    }

    public func segments(for workoutID: UUID) -> [WorkoutSegment] {
        (try? repository.fetchSegments(workoutID: workoutID)) ?? []
    }

    public func swimMetrics(for workoutID: UUID) -> SwimMetrics? {
        try? repository.fetchSwimMetrics(workoutID: workoutID)
    }

    public func swimLaps(for workoutID: UUID) -> [SwimLap] {
        (try? repository.fetchSwimLaps(workoutID: workoutID)) ?? []
    }

    public func track(for workoutID: UUID) -> WorkoutTrack? {
        try? repository.fetchTrack(workoutID: workoutID)
    }

    public func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
        statusMessage = "Скопировано в буфер обмена"
    }

    public func copyAIContext(for workout: Workout) {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let key = df.string(from: workout.startDate)
        let perf = dailyPerformance.first { $0.dateKey == key }
        let report = WorkoutExporters.exportAIContext(
            workout: workout,
            skiMetrics: skiMetrics(for: workout.id),
            segments: segments(for: workout.id),
            swimMetrics: swimMetrics(for: workout.id),
            recentPerformance: perf
        )
        copyToClipboard(report)
    }

    public func buildRecentPeriodAIReport(days: Int = 14) -> String {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        let recent = workouts.filter { $0.startDate >= cutoff }
        let latestPerf = dailyPerformance.last
        let latestBio = dailyBiometrics.last

        var lines: [String] = []
        lines.append("# PulseLab Summary – последние \(days) дней")
        lines.append("Всего тренировок: \(recent.count)")
        let totalKm = recent.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let totalTrimp = recent.compactMap(\.trimp).reduce(0, +)
        lines.append(String(format: "Общая дистанция: %.1f км | Суммарный TRIMP: %.0f", totalKm, totalTrimp))

        if let p = latestPerf {
            lines.append(String(format: "Текущая форма (%@): CTL %.1f | ATL %.1f | TSB %.1f | Recovery %.0f/100",
                                p.dateKey, p.ctl, p.atl, p.tsb, p.recoveryScore ?? 0))
        }
        if let b = latestBio {
            lines.append(String(format: "Биометрия (%@): HRV %.0f мс | RHR %.0f уд/мин | Сон %.1f ч",
                                b.dateKey, b.hrvSDNNMs ?? 0, b.restingHeartRateBpm ?? 0, (b.sleepTotalMinutes ?? 0) / 60.0))
        }
        lines.append("\n## Тренировки:")
        let df = DateFormatter()
        df.dateFormat = "dd.MM"
        for w in recent.prefix(15) {
            let km = (w.distanceMeters ?? 0) / 1000.0
            lines.append(String(format: "- %@ | %@ | %.2f км | %@ | HR %.0f | TRIMP %.0f",
                                df.string(from: w.startDate),
                                w.sportType.displayName,
                                km,
                                WorkoutExporters.formatDuration(w.durationSec),
                                w.avgHeartRate ?? 0,
                                w.trimp ?? 0))
        }
        return lines.joined(separator: "\n")
    }

    #if os(iOS)
    public func importFromHealthKit(daysBack: Int = 90) async {
        isBusy = true
        statusMessage = "Запрос доступа к Apple Health..."
        defer { isBusy = false }
        do {
            let importer = HealthKitImporter(repository: repository)
            try await importer.requestAuthorization()
            statusMessage = "Импорт тренировок и биометрии..."
            let report = try await importer.importRecentData(daysBack: daysBack)
            reloadAll()
            if report.warnings.isEmpty {
                statusMessage = "Импортировано тренировок: \(report.importedWorkouts)"
            } else {
                statusMessage = "Импортировано: \(report.importedWorkouts) (предупреждений: \(report.warnings.count))"
            }
        } catch {
            statusMessage = "HealthKit: \(error.localizedDescription)"
        }
    }
    #endif
}
