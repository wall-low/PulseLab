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
    private var healthSyncCoordinator: HealthKitSyncCoordinator?
    public var isHealthKitConnected: Bool = false
    public var lastHealthKitSyncDate: Date?
    public var historyImportProgress: Double?
    public var historyImportLabel: String?
    #endif

    public var workouts: [Workout] = []
    public var dailyPerformance: [DailyPerformance] = []
    public var dailyBiometrics: [DailyBiometrics] = []
    public var ecgRecordings: [ECGRecording] = []
    public var profile: AthleteProfile = AthleteProfile()
    public var weatherByWorkoutID: [UUID: WorkoutWeather] = [:]
    public var todayGlideForecast: GlideForecast?
    public var forecastLocationTitle: String = "Саратов"
    public var isLoadingForecast: Bool = false

    public var plannedSportToday: PlannedSportChoice = .auto {
        didSet { recomputeTodayDecision() }
    }
    public var morningFeelingToday: MorningFeeling = .normal {
        didSet { recomputeTodayDecision() }
    }

    public var weeklyZones7d: WeeklyZoneDistribution = .empty(days: 7)
    public var weeklyZones28d: WeeklyZoneDistribution = .empty(days: 28)
    public var perceivedLoad: PerceivedLoadInsight = .empty
    public var dailyRecommendation: DailyTrainingRecommendation = .empty
    public var runningAnalytics: RunningAnalyticsSummary = .empty
    #if os(iOS)
    private let locationFetcher = OneShotLocationFetcher()
    #endif

    public var discoveredPeers: [DiscoveredPeer] = []
    public var syncState: PeerSyncState = .idle
    public var statusMessage: String?
    public var isBusy: Bool = false

    // Garmin Personal API (ключ хранится локально на устройстве, в синк не передаётся)
    private static let garminKeyDefaultsKey = "pulselab_garmin_personal_api_key_v1"
    public var garminAPIKey: String = ""
    public var garminSyncProgress: Double?
    public var garminSyncLabel: String?
    public var lastGarminSyncDate: Date?
    public var isGarminConnected: Bool { !garminAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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

        #if os(iOS)
        let coordinator = HealthKitSyncCoordinator(repository: repository)
        self.healthSyncCoordinator = coordinator
        self.isHealthKitConnected = (try? repository.fetchStateValue(Bool.self, forKey: "hk_user_authorized_v1")) ?? false
        self.lastHealthKitSyncDate = try? repository.fetchStateValue(Date.self, forKey: "hk_last_sync_date_v1")

        let receiver = WatchConnectivityReceiver(repository: repository)
        receiver.onWorkoutMetadataReceived = { [weak self] in
            Task { @MainActor in
                self?.reloadAll()
                self?.statusMessage = "Получены данные с Apple Watch – обновляю Apple Health..."
                await self?.autoSyncHealthKitIfConnected()
            }
        }
        receiver.onError = { [weak self] msg in
            Task { @MainActor in
                self?.statusMessage = msg
            }
        }
        self.watchReceiver = receiver

        if self.isHealthKitConnected {
            Task {
                await coordinator.startObservers { [weak self] in
                    Task { @MainActor in
                        await self?.autoSyncHealthKitIfConnected()
                    }
                }
            }
        }
        #endif

        self.garminAPIKey = UserDefaults.standard.string(forKey: Self.garminKeyDefaultsKey) ?? ""
        self.lastGarminSyncDate = try? repository.fetchStateValue(Date.self, forKey: "garmin_last_sync_date_v1")

        reloadAll()
        manager.start()
    }

    public func reloadAll() {
        workouts = (try? repository.fetchWorkouts(limit: 5_000)) ?? []
        dailyPerformance = ((try? repository.fetchDailyPerformance(limitDays: 1_825)) ?? []).reversed()
        dailyBiometrics = ((try? repository.fetchDailyBiometrics(limitDays: 1_825)) ?? []).reversed()
        ecgRecordings = (try? repository.fetchECGRecordings(limit: 30, includeVoltage: false)) ?? []
        profile = (try? repository.fetchAthleteProfile()) ?? AthleteProfile()
        weatherByWorkoutID = (try? repository.fetchAllWorkoutWeather()) ?? [:]

        // Загружаем треки для последних 28 дней + последних 40 пробежек для расчёта зон и беговой аналитики
        let cutoff28 = Calendar.current.date(byAdding: .day, value: -28, to: Date()) ?? .distantPast
        var trackIDs = Set<UUID>()
        for w in workouts where !w.isDeleted && w.startDate >= cutoff28 {
            trackIDs.insert(w.id)
        }
        for w in workouts.filter({ !$0.isDeleted && $0.sportType == .running }).prefix(40) {
            trackIDs.insert(w.id)
        }
        var tracksMap: [UUID: WorkoutTrack] = [:]
        for id in trackIDs {
            if let t = try? repository.fetchTrack(workoutID: id) {
                tracksMap[id] = t
            }
        }

        let z7 = TrainingInsightsEngine.computeZoneDistribution(
            workouts: workouts,
            tracksByWorkoutID: tracksMap,
            profile: profile,
            days: 7
        )
        let z28 = TrainingInsightsEngine.computeZoneDistribution(
            workouts: workouts,
            tracksByWorkoutID: tracksMap,
            profile: profile,
            days: 28
        )
        let pLoad = TrainingInsightsEngine.computePerceivedLoadInsight(workouts: workouts)
        let runSummary = TrainingInsightsEngine.analyzeRunning(
            workouts: workouts,
            tracksByWorkoutID: tracksMap
        )

        self.weeklyZones7d = z7
        self.weeklyZones28d = z28
        self.perceivedLoad = pLoad
        self.runningAnalytics = runSummary
        recomputeTodayDecision()
    }

    public func recomputeTodayDecision() {
        self.dailyRecommendation = TrainingInsightsEngine.buildTodayDecision(
            plannedSport: plannedSportToday,
            feeling: morningFeelingToday,
            workouts: workouts,
            dailyPerformance: dailyPerformance,
            dailyBiometrics: dailyBiometrics,
            zone7d: weeklyZones7d,
            perceivedLoad: perceivedLoad,
            todayForecast: todayGlideForecast,
            runningSummary: runningAnalytics,
            profile: profile
        )
    }

    public func loadECGDetail(id: UUID) -> ECGRecording? {
        try? repository.fetchECGRecording(id: id)
    }

    public func copyECGPromptForAI(_ recording: ECGRecording) {
        let full = loadECGDetail(id: recording.id) ?? recording
        let text = WorkoutExporters.exportECGForAI(
            recording: full,
            profile: profile,
            recentWorkouts: workouts,
            recentBiometrics: dailyBiometrics
        )
        copyToClipboard(text)
        statusMessage = "ЭКГ + спортивный контекст скопированы для ИИ"
    }

    public func exportECGCSVText(_ recording: ECGRecording) -> String {
        let full = loadECGDetail(id: recording.id) ?? recording
        return WorkoutExporters.exportECGCSV(recording: full)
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

    /// Загружает прогноз скольжения на сегодня для выбранной локации (Саратов / Маркс / текущий GPS iPhone).
    public func refreshTodayGlideForecast() async {
        isLoadingForecast = true
        defer { isLoadingForecast = false }

        var lat = 51.5336 // Саратов по умолчанию
        var lon = 46.0343
        var title = profile.preferredWeatherLocation.displayName

        if let preset = profile.preferredWeatherLocation.presetCoordinates {
            lat = preset.lat
            lon = preset.lon
        } else {
            #if os(iOS)
            if let coord = await locationFetcher.fetchCoordinate() {
                lat = coord.latitude
                lon = coord.longitude
                title = "Твоя GPS-локация"
            } else if let lastGPS = latestWorkoutGPSCoordinate() {
                lat = lastGPS.lat
                lon = lastGPS.lon
                title = "Последний трек"
            } else {
                title = "Саратов"
            }
            #else
            if let lastGPS = latestWorkoutGPSCoordinate() {
                lat = lastGPS.lat
                lon = lastGPS.lon
                title = "Последний трек"
            } else {
                title = "Саратов"
            }
            #endif
        }

        do {
            let forecast = try await OpenMeteoWeatherService.fetchTodayGlideForecast(latitude: lat, longitude: lon)
            self.todayGlideForecast = forecast
            self.forecastLocationTitle = title
            self.recomputeTodayDecision()
        } catch {
            self.statusMessage = "Не удалось загрузить прогноз погоды: \(error.localizedDescription)"
        }
    }

    private func latestWorkoutGPSCoordinate() -> (lat: Double, lon: Double)? {
        for w in workouts where w.sportType.isSki || w.sportType == .running || w.sportType == .cycling {
            if let pt = track(for: w.id)?.gpsPoints.first {
                return (pt.latitude, pt.longitude)
            }
        }
        return nil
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
            #if os(iOS)
            watchReceiver?.pushHRProfileToWatch(maxHR: profile.maxHeartRate, restingHR: profile.restingHeartRate)
            #endif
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

    public var suggestedRestingHeartRate: Double? {
        let recent = dailyBiometrics.suffix(30).compactMap(\.restingHeartRateBpm).sorted()
        guard recent.count >= 3 else { return nil }
        let mid = recent.count / 2
        return recent.count % 2 == 0 ? (recent[mid - 1] + recent[mid]) / 2.0 : recent[mid]
    }

    /// Наблюдаемый HRmax по реальным тренировкам (берём 2-й по величине пик, чтобы отсечь одиночный сбой датчика).
    public var suggestedMaxHeartRate: Double? {
        let peaks = workouts
            .compactMap(\.maxHeartRate)
            .filter { $0 >= 150 && $0 <= 220 }
            .sorted(by: >)
        guard peaks.count >= 2 else { return peaks.first }
        return peaks[1]
    }

    public func updateWorkoutMetadata(_ workout: Workout) {
        var copy = workout
        let now = Date()
        copy.updatedAt = now
        copy.userUpdatedAt = now
        do {
            try repository.upsertWorkout(copy)
            try AnalysisOrchestrator.analyzeWorkout(id: copy.id, repository: repository)
            try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())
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

    public func clearLocalDatabase() {
        do {
            try repository.clearAllData()
            reloadAll()
            statusMessage = "Локальная база очищена – готова к синхронизации"
        } catch {
            statusMessage = "Ошибка очистки: \(error.localizedDescription)"
        }
    }

    public func exportBackupBlob() throws -> Data {
        try syncManager.exportBackupData()
    }

    public func importBackupBlob(_ data: Data) {
        isBusy = true
        defer { isBusy = false }
        do {
            let count = try syncManager.importBackupData(data)
            reloadAll()
            statusMessage = "Импортировано из файла: \(count) трен."
        } catch {
            statusMessage = "Ошибка импорта файла: \(error.localizedDescription)"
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
        var bodyParts: [String] = []
        if let age = profile.ageYears { bodyParts.append("Возраст: \(age) лет") }
        if let h = profile.heightCm { bodyParts.append(String(format: "Рост: %.0f см", h)) }
        if let w = profile.weightKg { bodyParts.append(String(format: "Вес: %.1f кг", w)) }
        bodyParts.append(String(format: "HRmax: %.0f / Покой: %.0f", profile.maxHeartRate, profile.restingHeartRate))
        lines.append("Профиль: " + bodyParts.joined(separator: " • "))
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
    /// Первичное подключение Apple Health (запрашивает доступ один раз, включает авто-синк и observer).
    public func connectAppleHealth() async {
        guard let coordinator = healthSyncCoordinator else { return }
        isBusy = true
        statusMessage = "Запрос доступа к Apple Здоровью..."
        defer { isBusy = false }
        do {
            try await coordinator.requestAuthorization()
            isHealthKitConnected = true
            await coordinator.startObservers { [weak self] in
                Task { @MainActor in
                    await self?.autoSyncHealthKitIfConnected()
                }
            }
            statusMessage = "Синхронизация с Apple Здоровьем..."
            if let report = try await coordinator.syncIncremental() {
                let now = Date()
                lastHealthKitSyncDate = now
                try? repository.saveStateValue(now, forKey: "hk_last_sync_date_v1")
                reloadAll()
                statusMessage = "Apple Здоровье подключено (тренировок: \(report.importedWorkouts))"
            }
        } catch {
            statusMessage = "HealthKit: \(error.localizedDescription)"
        }
    }

    /// Тихая автоматическая инкрементальная синхронизация при открытии приложения, pull-to-refresh или сигнале от Watch.
    public func autoSyncHealthKitIfConnected(showToastIfEmpty: Bool = false) async {
        guard isHealthKitConnected, let coordinator = healthSyncCoordinator else { return }
        do {
            guard let report = try await coordinator.syncIncremental() else { return }
            let now = Date()
            lastHealthKitSyncDate = now
            try? repository.saveStateValue(now, forKey: "hk_last_sync_date_v1")
            let changes = report.importedWorkouts + report.deletedWorkouts + report.backfilledRoutes
            reloadAll()
            if changes > 0 {
                statusMessage = "Обновлено из Apple Здоровья (+\(report.importedWorkouts) трен.)"
            } else if showToastIfEmpty {
                statusMessage = "Все тренировки уже актуальны"
            }
        } catch {
            if showToastIfEmpty {
                statusMessage = "HealthKit: \(error.localizedDescription)"
            }
        }
    }

    public func importFromHealthKit(daysBack: Int = 90) async {
        guard let coordinator = healthSyncCoordinator else { return }
        isBusy = true
        statusMessage = "Полный переимпорт за \(daysBack) дней..."
        defer { isBusy = false }
        do {
            // Всегда запрашиваем права при ручном переимпорте, чтобы подхватить новые типы (рост, вес, усилие Watch)
            try await coordinator.requestAuthorization()
            isHealthKitConnected = true
            let report = try await coordinator.fullImport(daysBack: daysBack)
            let now = Date()
            lastHealthKitSyncDate = now
            try? repository.saveStateValue(now, forKey: "hk_last_sync_date_v1")
            reloadAll()
            if report.warnings.isEmpty {
                statusMessage = "Переимпортировано тренировок: \(report.importedWorkouts)"
            } else {
                statusMessage = "Импортировано: \(report.importedWorkouts) (предупреждений: \(report.warnings.count))"
            }
        } catch {
            statusMessage = "HealthKit: \(error.localizedDescription)"
        }
    }

    /// Фаза 1: быстрый импорт истории за 1 / 3 / 5 лет порциями по 6 месяцев с прогресс-баром.
    public func importMultiYearHistory(years: Int) async {
        guard let coordinator = healthSyncCoordinator else { return }
        isBusy = true
        historyImportProgress = 0.02
        historyImportLabel = "Подготовка..."
        defer {
            isBusy = false
            historyImportProgress = nil
            historyImportLabel = nil
        }
        do {
            if !isHealthKitConnected {
                try await coordinator.requestAuthorization()
                isHealthKitConnected = true
            }
            let count = try await coordinator.importHistoricalArchive(yearsBack: years) { [weak self] progress, label in
                Task { @MainActor in
                    self?.historyImportProgress = progress
                    self?.historyImportLabel = label
                }
            }
            reloadAll()
            statusMessage = "История за \(years) г. загружена (\(count) трен.)"
        } catch {
            statusMessage = "Ошибка загрузки истории: \(error.localizedDescription)"
        }
    }

    /// Фаза 2: ленивая загрузка GPS и детального пульса для выбранной старой тренировки.
    public func loadDetailedTrackFromHealthKit(workoutID: UUID) async {
        guard let coordinator = healthSyncCoordinator else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let loaded = try await coordinator.loadDetailedTrack(workoutID: workoutID)
            reloadAll()
            statusMessage = loaded ? "GPS и пульс загружены и проанализированы" : "Тренировка не найдена в Apple Здоровье"
        } catch {
            statusMessage = "Ошибка загрузки GPS: \(error.localizedDescription)"
        }
    }

    /// Пакетная догрузка GPS, пульса и погоды для всех лыжных тренировок.
    public func backfillAllSkiWorkouts() async {
        guard let coordinator = healthSyncCoordinator else { return }
        isBusy = true
        historyImportProgress = 0.02
        historyImportLabel = "Поиск лыжных тренировок..."
        defer {
            isBusy = false
            historyImportProgress = nil
            historyImportLabel = nil
        }
        do {
            let count = try await coordinator.backfillAllSkiWorkouts { [weak self] progress, label in
                Task { @MainActor in
                    self?.historyImportProgress = progress
                    self?.historyImportLabel = label
                }
            }
            reloadAll()
            statusMessage = "Догружено лыжных тренировок: \(count)"
        } catch {
            statusMessage = "Ошибка догрузки лыж: \(error.localizedDescription)"
        }
    }
    #endif

    // MARK: - Garmin Connect Personal API (доступно на iPhone и Mac)

    public func saveGarminAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.garminAPIKey = trimmed
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.garminKeyDefaultsKey)
            statusMessage = "Ключ Garmin удалён"
        } else {
            UserDefaults.standard.set(trimmed, forKey: Self.garminKeyDefaultsKey)
            statusMessage = "Ключ Garmin сохранён"
        }
    }

    public func syncFromGarmin(limit: Int = 40) async {
        let key = garminAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            statusMessage = "Сначала вставь Garmin Personal API Key"
            return
        }
        isBusy = true
        garminSyncProgress = 0.03
        garminSyncLabel = "Подключение к Garmin..."
        defer {
            isBusy = false
            garminSyncProgress = nil
            garminSyncLabel = nil
        }
        do {
            let report = try await GarminPersonalAPIService.sync(
                apiKey: key,
                repository: repository,
                limit: limit
            ) { [weak self] progress, label in
                Task { @MainActor in
                    self?.garminSyncProgress = progress
                    self?.garminSyncLabel = label
                }
            }
            let now = Date()
            self.lastGarminSyncDate = now
            try? repository.saveStateValue(now, forKey: "garmin_last_sync_date_v1")
            reloadAll()
            statusMessage = "Garmin: \(report.importedWorkouts) трен. (\(report.withFullFIT) с GPS/кругами)"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// Тихая автопроверка новых тренировок Garmin при входе в приложение (не чаще раза в 5 минут) или по pull-to-refresh.
    public func autoSyncGarminIfConnected(force: Bool = false) async {
        guard isGarminConnected, !isBusy else { return }
        if !force, let last = lastGarminSyncDate, Date().timeIntervalSince(last) < 300 {
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let report = try await GarminPersonalAPIService.sync(
                apiKey: garminAPIKey,
                repository: repository,
                limit: 10
            )
            let now = Date()
            self.lastGarminSyncDate = now
            try? repository.saveStateValue(now, forKey: "garmin_last_sync_date_v1")
            reloadAll()
            if report.withFullFIT > 0 {
                statusMessage = "Garmin: загружено новых тренировок с GPS: \(report.withFullFIT)"
            } else if force {
                statusMessage = "Garmin: новых тренировок нет"
            }
        } catch {
            if force {
                statusMessage = error.localizedDescription
            }
        }
    }
}
