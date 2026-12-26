#if os(iOS)
import Foundation
import HealthKit
import CoreLocation
import PulseLabCore

public struct HealthKitImportReport: Sendable {
    public let importedWorkouts: Int
    public let deletedWorkouts: Int
    public let backfilledRoutes: Int
    public let warnings: [String]
}

/// Сериализованный координатор инкрементального авто-синка с Apple Health:
/// - HKAnchoredObjectQuery (тянет только новые и удалённые тренировки, anchor сохраняется в SQLite ПОСЛЕ записи)
/// - HKObserverQuery (реагирует на новые тренировки и маршруты, пока приложение открыто)
/// - Догрузка запаздывающих GPS-маршрутов / пульса за последние 48 ч (когда HKWorkout пришёл с часов раньше HKWorkoutRoute)
/// - Скользящее обновление биометрии (HRV, RHR, сон, VO2Max) за последние 5 дней
/// - Coalescing: повторные триггеры во время активного синка схлопываются в один дополнительный проход.
public actor HealthKitSyncCoordinator {
    private let importer: HealthKitImporter
    private var isSyncing = false
    private var needsAnotherPass = false

    public init(repository: PulseLabRepository) {
        self.importer = HealthKitImporter(repository: repository)
    }

    public func requestAuthorization() async throws {
        try await importer.requestAuthorization()
    }

    public func startObservers(onUpdate: @escaping @Sendable () -> Void) {
        importer.startObservers(onUpdate: onUpdate)
    }

    public func syncIncremental() async throws -> HealthKitImportReport? {
        if isSyncing {
            needsAnotherPass = true
            return nil
        }
        isSyncing = true
        defer { isSyncing = false }

        var lastReport = try await importer.syncIncremental()
        while needsAnotherPass {
            needsAnotherPass = false
            lastReport = try await importer.syncIncremental()
        }
        return lastReport
    }

    public func fullImport(daysBack: Int = 90) async throws -> HealthKitImportReport {
        if isSyncing {
            needsAnotherPass = true
            return HealthKitImportReport(importedWorkouts: 0, deletedWorkouts: 0, backfilledRoutes: 0, warnings: [])
        }
        isSyncing = true
        defer { isSyncing = false }
        return try await importer.importRecentData(daysBack: daysBack)
    }

    public func importHistoricalArchive(
        yearsBack: Int,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> Int {
        if isSyncing { return 0 }
        isSyncing = true
        defer { isSyncing = false }
        return try await importer.importHistoricalSummaries(yearsBack: yearsBack, onProgress: onProgress)
    }

    public func loadDetailedTrack(workoutID: UUID) async throws -> Bool {
        try await importer.loadDetailedTrack(workoutID: workoutID)
    }

    public func backfillAllSkiWorkouts(
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> Int {
        if isSyncing { return 0 }
        isSyncing = true
        defer { isSyncing = false }
        return try await importer.backfillAllSkiWorkouts(onProgress: onProgress)
    }
}

/// Импортёр тренировок, событий пауз/кругов, GPS-маршрутов, пульса, плавания и биометрии из Apple Health.
public final class HealthKitImporter: @unchecked Sendable {
    private static let workoutAnchorKey = "hk_workout_anchor_v1"
    private static let pendingDetailIDsKey = "hk_pending_detail_ids_v1"
    private static let authorizedKey = "hk_user_authorized_v1"

    private let store = HKHealthStore()
    private let repository: PulseLabRepository
    private var observerQueries: [HKObserverQuery] = []

    public init(repository: PulseLabRepository) {
        self.repository = repository
    }

    public var hasCompletedInitialAuthorization: Bool {
        (try? repository.fetchStateValue(Bool.self, forKey: Self.authorizedKey)) ?? false
    }

    public func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw NSError(domain: "PulseLab", code: 1, userInfo: [NSLocalizedDescriptionKey: "HealthKit недоступен на этом устройстве"])
        }

        var readTypes: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute(),
            HKQuantityType(.heartRate),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.vo2Max),
            HKQuantityType(.respiratoryRate),
            HKQuantityType(.appleSleepingWristTemperature),
            HKQuantityType(.heartRateRecoveryOneMinute),
            HKQuantityType(.runningPower),
            HKQuantityType(.runningGroundContactTime),
            HKQuantityType(.runningVerticalOscillation),
            HKQuantityType(.runningStrideLength),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.swimmingStrokeCount),
            HKQuantityType(.height),
            HKQuantityType(.bodyMass),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.electrocardiogramType()
        ]

        if let dob = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            readTypes.insert(dob)
        }
        if let sex = HKObjectType.characteristicType(forIdentifier: .biologicalSex) {
            readTypes.insert(sex)
        }

        if #available(iOS 18.0, *) {
            readTypes.insert(HKQuantityType(.distanceCrossCountrySkiing))
            readTypes.insert(HKQuantityType(.crossCountrySkiingSpeed))
            readTypes.insert(HKQuantityType(.workoutEffortScore))
            readTypes.insert(HKQuantityType(.estimatedWorkoutEffortScore))
        }
        if #available(iOS 27.0, *) {
            readTypes.insert(HKQuantityType(.heartRateVariabilityRMSSD))
        }

        try await store.requestAuthorization(toShare: [], read: readTypes)
        try? repository.saveStateValue(true, forKey: Self.authorizedKey)
    }

    /// Запускает HKObserverQuery для тренировок и GPS-маршрутов (работает без Background Delivery, пока приложение активно).
    public func startObservers(onUpdate: @escaping @Sendable () -> Void) {
        guard HKHealthStore.isHealthDataAvailable(), observerQueries.isEmpty else { return }

        let types: [HKSampleType] = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute()
        ]
        for type in types {
            let q = HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
                defer { completionHandler() }
                if error == nil {
                    onUpdate()
                }
            }
            store.execute(q)
            observerQueries.append(q)
        }
    }

    /// Быстрый инкрементальный синк по сохранённому HKQueryAnchor + догрузка запаздывающих GPS-маршрутов + биометрия за 5 дней.
    public func syncIncremental() async throws -> HealthKitImportReport {
        guard HKHealthStore.isHealthDataAvailable() else {
            return HealthKitImportReport(importedWorkouts: 0, deletedWorkouts: 0, backfilledRoutes: 0, warnings: [])
        }

        let currentAnchor = loadAnchor()
        // Если anchor ещё нет (первый авто-синк), ограничиваем первичный срез 90 днями
        let predicate: NSPredicate? = currentAnchor == nil
            ? HKQuery.predicateForSamples(
                withStart: Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? .distantPast,
                end: Date(),
                options: .strictStartDate
            )
            : nil

        let (added, deleted, nextAnchor) = try await fetchAnchoredWorkouts(predicate: predicate, anchor: currentAnchor)
        var warnings: [String] = []
        var pendingIDs = Set((try? repository.fetchStateValue([String].self, forKey: Self.pendingDetailIDsKey)) ?? [])

        // 1. Импортируем новые/изменённые тренировки
        for hk in added {
            let needsBackfill = try await processSingleWorkout(hk, warnings: &warnings)
            if needsBackfill {
                pendingIDs.insert(hk.uuid.uuidString)
            } else {
                pendingIDs.remove(hk.uuid.uuidString)
            }
        }

        // 2. Обрабатываем удалённые в Apple Health тренировки
        var deletedCount = 0
        for del in deleted {
            if var existing = try repository.fetchWorkout(id: del.uuid), !existing.isDeleted {
                existing.isDeleted = true
                existing.updatedAt = Date()
                try repository.upsertWorkout(existing)
                deletedCount += 1
            }
            pendingIDs.remove(del.uuid.uuidString)
        }

        // 3. Догружаем хвосты (если HKWorkout пришёл с часов раньше, чем HKWorkoutRoute / пульс)
        var backfilledCount = 0
        if !pendingIDs.isEmpty {
            let cutoff = Calendar.current.date(byAdding: .hour, value: -72, to: Date()) ?? .distantPast
            let uuids = pendingIDs.compactMap(UUID.init(uuidString:))
            if !uuids.isEmpty {
                let pendingPred = HKQuery.predicateForObjects(with: Set(uuids))
                let pendingWorkouts = (try? await fetchWorkouts(predicate: pendingPred)) ?? []
                for hk in pendingWorkouts {
                    if hk.startDate < cutoff {
                        pendingIDs.remove(hk.uuid.uuidString)
                        continue
                    }
                    let stillMissing = try await processSingleWorkout(hk, warnings: &warnings)
                    if !stillMissing {
                        pendingIDs.remove(hk.uuid.uuidString)
                        backfilledCount += 1
                    }
                }
            }
        }
        try? repository.saveStateValue(Array(pendingIDs), forKey: Self.pendingDetailIDsKey)

        // 4. Обновляем биометрию за последние 5 дней + профиль тела + записи ЭКГ
        let bioStart = Calendar.current.date(byAdding: .day, value: currentAnchor == nil ? -90 : -5, to: Date()) ?? .distantPast
        try await importBiometrics(startDate: bioStart, warnings: &warnings)
        await importAthleteBodyProfile()
        await importECGRecordings(daysBack: currentAnchor == nil ? 90 : 14, warnings: &warnings)

        // Всегда пересчитываем Recovery/Readiness и ATL/CTL/TSB, чтобы свежий сон/HRV/RHR сразу отражались даже в дни отдыха
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())

        // 5. Продвигаем anchor ТОЛЬКО после успешной записи в SQLite
        if let nextAnchor {
            saveAnchor(nextAnchor)
        }

        return HealthKitImportReport(
            importedWorkouts: added.count,
            deletedWorkouts: deletedCount,
            backfilledRoutes: backfilledCount,
            warnings: warnings
        )
    }

    /// Полный переимпорт за N дней (резервная кнопка в Настройках). Сбрасывает anchor и синхронизирует заново.
    public func importRecentData(daysBack: Int = 90) async throws -> HealthKitImportReport {
        let startDate = Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? .distantPast
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: Date(), options: .strictStartDate)

        var warnings: [String] = []
        let (hkWorkouts, _, freshAnchor) = try await fetchAnchoredWorkouts(predicate: predicate, anchor: nil)
        var pendingIDs = Set<String>()

        for hk in hkWorkouts {
            let needsBackfill = try await processSingleWorkout(hk, warnings: &warnings)
            if needsBackfill {
                pendingIDs.insert(hk.uuid.uuidString)
            }
        }

        try? repository.saveStateValue(Array(pendingIDs), forKey: Self.pendingDetailIDsKey)
        try await importBiometrics(startDate: startDate, warnings: &warnings)
        await importAthleteBodyProfile()
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())

        if let freshAnchor {
            saveAnchor(freshAnchor)
        }

        return HealthKitImportReport(
            importedWorkouts: hkWorkouts.count,
            deletedWorkouts: 0,
            backfilledRoutes: 0,
            warnings: warnings
        )
    }

    /// Фаза 1: быстрый и безопасный импорт многолетней истории (1–5 лет) порциями по 6 месяцев.
    /// Читает сводки тренировок, средний/макс пульс (через HKStatistics) и биометрию БЕЗ тяжёлых GPS-треков и без массовых запросов к Open-Meteo.
    public func importHistoricalSummaries(
        yearsBack: Int,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> Int {
        let totalChunks = max(1, yearsBack * 2) // порции по 6 месяцев
        let calendar = Calendar.current
        let now = Date()
        let yearDF = DateFormatter()
        yearDF.dateFormat = "LLL yyyy"
        yearDF.locale = Locale(identifier: "ru_RU")

        var totalImported = 0
        var warnings: [String] = []
        let profile = (try? repository.fetchAthleteProfile()) ?? AthleteProfile()

        for chunk in 0..<totalChunks {
            let end = calendar.date(byAdding: .month, value: -(chunk * 6), to: now) ?? now
            let start = calendar.date(byAdding: .month, value: -((chunk + 1) * 6), to: now) ?? .distantPast
            let label = "\(yearDF.string(from: start)) – \(yearDF.string(from: end))"
            onProgress(Double(chunk) / Double(totalChunks), "Загрузка: \(label)...")

            let pred = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let workouts = try await fetchWorkouts(predicate: pred)

            // Одной транзакцией на каждые 6 месяцев – в 20x быстрее и без подвисаний диска
            try repository.db.transaction {
                for hk in workouts {
                    let sport = mapSport(hk)
                    let dist = resolveDistanceMeters(for: hk, sport: sport)
                    let elevGain = (hk.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
                    let elevLoss = (hk.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity)?.doubleValue(for: .meter())
                    let poolLen = (hk.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
                    let kcal = hk.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
                    let hrStats = hk.statistics(for: HKQuantityType(.heartRate))
                    let bpmUnit = HKUnit.count().unitDivided(by: .minute())
                    let avgHR = hrStats?.averageQuantity()?.doubleValue(for: bpmUnit)
                    let maxHR = hrStats?.maximumQuantity()?.doubleValue(for: bpmUnit)
                    let events = extractWorkoutEvents(from: hk)
                    let effortRPE = extractEffortScore(from: hk)

                    let trimp = PerformanceEngine.calculateTRIMP(
                        hrPoints: [],
                        durationSec: hk.duration,
                        avgHeartRate: avgHR,
                        rpe: effortRPE,
                        events: events,
                        profile: profile
                    )

                    let workout = Workout(
                        id: hk.uuid,
                        sportType: sport,
                        startDate: hk.startDate,
                        endDate: hk.endDate,
                        durationSec: hk.duration,
                        distanceMeters: dist,
                        elevationGainMeters: elevGain,
                        elevationLossMeters: elevLoss,
                        avgHeartRate: avgHR,
                        maxHeartRate: maxHR,
                        activeEnergyKcal: kcal,
                        trimp: trimp,
                        rpe: effortRPE,
                        poolLengthMeters: poolLen,
                        sourceApp: hk.sourceRevision.source.name,
                        updatedAt: Date()
                    )
                    try repository.upsertWorkout(workout)
                    if !events.isEmpty {
                        try repository.replaceWorkoutEvents(workoutID: hk.uuid, events: events)
                    }
                    totalImported += 1
                }
            }

            // Биометрия (сон, HRV, пульс покоя, VO2Max) за эти 6 месяцев
            try await importBiometrics(startDate: start, endDate: end, warnings: &warnings)
        }

        onProgress(0.95, "Пересчёт формы и базы за все годы...")
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())
        onProgress(1.0, "Готово! Загружено тренировок: \(totalImported)")
        return totalImported
    }

    /// Фаза 2: ленивая загрузка детального GPS-трека и пульса для одной старой тренировки по нажатию.
    public func loadDetailedTrack(workoutID: UUID) async throws -> Bool {
        let pred = HKQuery.predicateForObject(with: workoutID)
        let matches = try await fetchWorkouts(predicate: pred)
        guard let hk = matches.first else { return false }
        var warnings: [String] = []
        _ = try await processSingleWorkout(hk, warnings: &warnings)
        return true
    }

    /// Пакетная догрузка GPS, пульса (из Apple Watch по времени тренировки), SkiMetrics и погоды для всех лыжных тренировок.
    public func backfillAllSkiWorkouts(
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> Int {
        let allWorkouts = try repository.fetchWorkouts(limit: 5_000)
        let skiWorkouts = allWorkouts.filter { $0.sportType.isSki && !$0.isDeleted }
        let targets = skiWorkouts.filter { w in
            let hasSki = (try? repository.fetchSkiMetrics(workoutID: w.id)) != nil
            let hasWeather = (try? repository.fetchWorkoutWeather(workoutID: w.id)) != nil
            let hasHR = (w.avgHeartRate ?? 0) > 40
            return !(hasSki && hasWeather && hasHR)
        }
        guard !targets.isEmpty else {
            onProgress(1.0, "Все лыжные тренировки уже обработаны")
            return 0
        }

        var updated = 0
        var warnings: [String] = []
        for (idx, w) in targets.enumerated() {
            onProgress(Double(idx) / Double(targets.count), "Лыжи \(idx + 1) из \(targets.count)...")
            let pred = HKQuery.predicateForObject(with: w.id)
            if let hk = (try? await fetchWorkouts(predicate: pred))?.first {
                _ = try? await processSingleWorkout(hk, warnings: &warnings)
                updated += 1
                // Пауза 200 мс, чтобы бережно обращаться к Open-Meteo
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())
        onProgress(1.0, "Обновлено лыжных тренировок: \(updated)")
        return updated
    }

    // MARK: - Single Workout Processing

    /// Возвращает `true`, если для уличной тренировки ещё не долетел GPS-маршрут или пульс (нужна повторная проверка).
    private func processSingleWorkout(_ hk: HKWorkout, warnings: inout [String]) async throws -> Bool {
        let sport = mapSport(hk)
        let poolLen = (hk.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
        let elevGain = (hk.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        let elevLoss = (hk.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity)?.doubleValue(for: .meter())
        let hkWeatherTempC = (hk.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity)?.doubleValue(for: .degreeCelsius())
        let hkWeatherHumidity: Double? = (hk.metadata?[HKMetadataKeyWeatherHumidity] as? HKQuantity).map { $0.doubleValue(for: .percent()) * 100.0 }
        let events = extractWorkoutEvents(from: hk)

        var hrPoints: [HRPoint] = []
        do {
            hrPoints = try await fetchHeartRatePoints(for: hk)
        } catch {
            warnings.append("HR (\(hk.uuid.uuidString.prefix(6))): \(error.localizedDescription)")
        }

        var gpsPoints: [GPSPoint] = []
        do {
            gpsPoints = try await fetchGPSPoints(for: hk)
        } catch {
            warnings.append("GPS (\(hk.uuid.uuidString.prefix(6))): \(error.localizedDescription)")
        }

        let pauses = events.filter { $0.eventType == .pause }
        let avgHR = SkiEngine.timeWeightedAverageHR(
            in: 0...max(1, hk.endDate.timeIntervalSince(hk.startDate)),
            from: hrPoints,
            pauses: pauses
        )
        let maxHR = hrPoints.filter { $0.bpm > 30 && $0.bpm < 240 }.map(\.bpm).max()
        let dist = resolveDistanceMeters(for: hk, sport: sport)
        let kcal = hk.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let effortResult = await fetchEffortScore(for: hk)
        let effortRPE = effortResult?.score ?? extractEffortScore(from: hk)
        let effortIsEst = effortResult?.isEstimated ?? false

        // Биомеханика бега (Apple Watch) и 1-минутное восстановление пульса (HRR 1 мин)
        let runPower = hk.statistics(for: HKQuantityType(.runningPower))?.averageQuantity()?.doubleValue(for: .watt())
        let runGCT = hk.statistics(for: HKQuantityType(.runningGroundContactTime))?.averageQuantity()?.doubleValue(for: .secondUnit(with: .milli))
        let runVertOsc = hk.statistics(for: HKQuantityType(.runningVerticalOscillation))?.averageQuantity()?.doubleValue(for: .meterUnit(with: .centi))
        let runStride = hk.statistics(for: HKQuantityType(.runningStrideLength))?.averageQuantity()?.doubleValue(for: .meter())
        let hrr1Min = await fetchHeartRateRecovery1Min(for: hk)

        let workout = Workout(
            id: hk.uuid,
            sportType: sport,
            startDate: hk.startDate,
            endDate: hk.endDate,
            durationSec: hk.duration,
            distanceMeters: dist,
            elevationGainMeters: elevGain,
            elevationLossMeters: elevLoss,
            avgHeartRate: avgHR,
            maxHeartRate: maxHR,
            activeEnergyKcal: kcal,
            rpe: effortRPE,
            rpeIsEstimated: effortRPE != nil ? effortIsEst : nil,
            heartRateRecovery1Min: hrr1Min,
            avgRunningPowerWatts: runPower,
            avgGroundContactTimeMs: runGCT,
            avgVerticalOscillationCm: runVertOsc,
            avgStrideLengthM: runStride,
            temperatureCelsius: hkWeatherTempC,
            poolLengthMeters: poolLen,
            sourceApp: hk.sourceRevision.source.name,
            updatedAt: Date()
        )
        try repository.upsertWorkout(workout)

        if !events.isEmpty {
            try repository.replaceWorkoutEvents(workoutID: hk.uuid, events: events)
        }

        if !gpsPoints.isEmpty || !hrPoints.isEmpty {
            try repository.saveTrack(WorkoutTrack(
                workoutID: hk.uuid,
                gpsPoints: gpsPoints,
                hrPoints: hrPoints,
                motionSummaryJSON: nil,
                updatedAt: Date()
            ))
        }

        if sport.isSwim {
            do {
                let laps = try await fetchSwimLaps(for: hk, poolLength: poolLen)
                if !laps.isEmpty {
                    try repository.replaceSwimLaps(workoutID: hk.uuid, laps: laps)
                }
            } catch {
                warnings.append("Swim laps (\(hk.uuid.uuidString.prefix(6))): \(error.localizedDescription)")
            }
        }

        try AnalysisOrchestrator.analyzeWorkout(id: hk.uuid, repository: repository)

        // Погода для лыж: приоритет родным метаданным Apple Watch (температура/влажность),
        // а ветер и свежий снег за 12 ч дополняем через Open-Meteo по GPS-координатам.
        if sport.isSki, (try? repository.fetchWorkoutWeather(workoutID: hk.uuid)) == nil {
            var resolvedWeather: WorkoutWeather?
            let fallbackCoord = (try? repository.fetchAthleteProfile())?.preferredWeatherLocation.presetCoordinates
                ?? SkiWeatherLocation.saratov.presetCoordinates
            let weatherLat = gpsPoints.first?.latitude ?? fallbackCoord?.lat
            let weatherLon = gpsPoints.first?.longitude ?? fallbackCoord?.lon

            if let lat = weatherLat, let lon = weatherLon,
               var om = try? await OpenMeteoWeatherService.fetchWorkoutWeather(
                    workoutID: hk.uuid,
                    latitude: lat,
                    longitude: lon,
                    date: hk.startDate
               ) {
                if let appleTemp = hkWeatherTempC { om.temperatureC = appleTemp }
                if let appleHum = hkWeatherHumidity, appleHum > 0 && appleHum <= 100 { om.humidityPercent = appleHum }
                let reassessed = SkiWeatherEngine.assessGlide(
                    temperatureC: om.temperatureC,
                    humidityPercent: om.humidityPercent,
                    windSpeedMps: om.windSpeedMps,
                    snowfallCm: om.snowfallCm,
                    precipitationMm: om.precipitationMm
                )
                om.glideScore = reassessed.glideScore
                om.glideRating = reassessed.rating
                om.summary = reassessed.headline
                resolvedWeather = om
            } else if let appleTemp = hkWeatherTempC {
                let hum = hkWeatherHumidity ?? 75.0
                let assess = SkiWeatherEngine.assessGlide(
                    temperatureC: appleTemp,
                    humidityPercent: hum,
                    windSpeedMps: 2.5,
                    snowfallCm: 0,
                    precipitationMm: 0
                )
                resolvedWeather = WorkoutWeather(
                    workoutID: hk.uuid,
                    temperatureC: appleTemp,
                    humidityPercent: hum,
                    windSpeedMps: 2.5,
                    glideScore: assess.glideScore,
                    glideRating: assess.rating,
                    summary: assess.headline
                )
            }

            if let weather = resolvedWeather {
                try? repository.saveWorkoutWeather(weather)
                if var saved = try? repository.fetchWorkout(id: hk.uuid) {
                    var changed = false
                    if saved.temperatureCelsius == nil {
                        saved.temperatureCelsius = weather.temperatureC
                        changed = true
                    }
                    if saved.snowCondition == nil {
                        let assess = SkiWeatherEngine.assessGlide(
                            temperatureC: weather.temperatureC,
                            humidityPercent: weather.humidityPercent,
                            windSpeedMps: weather.windSpeedMps,
                            snowfallCm: weather.snowfallCm,
                            precipitationMm: weather.precipitationMm
                        )
                        saved.snowCondition = assess.suggestedSnow
                        changed = true
                    }
                    if changed {
                        saved.updatedAt = Date()
                        try? repository.upsertWorkout(saved)
                    }
                }
            }
        }

        let isRecentOutdoor = (sport.isSki || sport == .running || sport == .cycling)
            && Date().timeIntervalSince(hk.endDate) < 72 * 3600
        return isRecentOutdoor && (gpsPoints.isEmpty || hrPoints.isEmpty)
    }

    // MARK: - Anchor Persistence

    private func loadAnchor() -> HKQueryAnchor? {
        guard let b64 = try? repository.fetchStateValue(String.self, forKey: Self.workoutAnchorKey),
              let data = Data(base64Encoded: b64) else {
            return nil
        }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private func saveAnchor(_ anchor: HKQueryAnchor) {
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true) {
            try? repository.saveStateValue(data.base64EncodedString(), forKey: Self.workoutAnchorKey)
        }
    }

    private func fetchAnchoredWorkouts(
        predicate: NSPredicate?,
        anchor: HKQueryAnchor?
    ) async throws -> (added: [HKWorkout], deleted: [HKDeletedObject], newAnchor: HKQueryAnchor?) {
        try await withCheckedThrowingContinuation { cont in
            let q = HKAnchoredObjectQuery(
                type: .workoutType(),
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, samples, deletedObjects, newAnchor, error in
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                let workouts = (samples as? [HKWorkout]) ?? []
                cont.resume(returning: (workouts, deletedObjects ?? [], newAnchor))
            }
            store.execute(q)
        }
    }

    // MARK: - Helpers

    /// Читает оценку тяжести (1–10) Apple Watch из статистики тренировки (быстро, для массового импорта).
    private func extractEffortScore(from hk: HKWorkout) -> Int? {
        if #available(iOS 18.0, *) {
            let unit = HKUnit.appleEffortScore()
            if let manual = hk.statistics(for: HKQuantityType(.workoutEffortScore))?.averageQuantity()?.doubleValue(for: unit),
               manual >= 1 && manual <= 10 {
                return Int(manual.rounded())
            }
            if let est = hk.statistics(for: HKQuantityType(.estimatedWorkoutEffortScore))?.averageQuantity()?.doubleValue(for: unit),
               est >= 1 && est <= 10 {
                return Int(est.rounded())
            }
        }
        return nil
    }

    /// Читает оценку усилия (1–10) по связанным семплам тренировки (iOS 18+ workoutEffortScore).
    private func fetchEffortScore(for workout: HKWorkout) async -> (score: Int, isEstimated: Bool)? {
        if #available(iOS 18.0, *) {
            let unit = HKUnit.appleEffortScore()
            let relatedPred = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
            if let manual = (try? await fetchQuantitySamples(type: HKQuantityType(.workoutEffortScore), predicate: relatedPred))?.last {
                let val = manual.quantity.doubleValue(for: unit)
                if val >= 1 && val <= 10 { return (Int(val.rounded()), false) }
            }
            if let est = (try? await fetchQuantitySamples(type: HKQuantityType(.estimatedWorkoutEffortScore), predicate: relatedPred))?.last {
                let val = est.quantity.doubleValue(for: unit)
                if val >= 1 && val <= 10 { return (Int(val.rounded()), true) }
            }
            let timePred = HKQuery.predicateForSamples(
                withStart: workout.startDate.addingTimeInterval(-60),
                end: workout.endDate.addingTimeInterval(600),
                options: []
            )
            if let manual = (try? await fetchQuantitySamples(type: HKQuantityType(.workoutEffortScore), predicate: timePred))?.last {
                let val = manual.quantity.doubleValue(for: unit)
                if val >= 1 && val <= 10 { return (Int(val.rounded()), false) }
            }
            if let est = (try? await fetchQuantitySamples(type: HKQuantityType(.estimatedWorkoutEffortScore), predicate: timePred))?.last {
                let val = est.quantity.doubleValue(for: unit)
                if val >= 1 && val <= 10 { return (Int(val.rounded()), true) }
            }
        }
        return nil
    }

    private func fetchHeartRateRecovery1Min(for workout: HKWorkout) async -> Double? {
        let pred = HKQuery.predicateForSamples(
            withStart: workout.endDate.addingTimeInterval(-30),
            end: workout.endDate.addingTimeInterval(300),
            options: []
        )
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        if let sample = (try? await fetchQuantitySamples(type: HKQuantityType(.heartRateRecoveryOneMinute), predicate: pred))?.first {
            let val = sample.quantity.doubleValue(for: bpmUnit)
            if val > 0 && val < 120 { return val }
        }
        return nil
    }

    private func resolveDistanceMeters(for hk: HKWorkout, sport: SportType) -> Double? {
        if sport.isSki {
            if #available(iOS 18.0, *),
               let skiDist = hk.statistics(for: HKQuantityType(.distanceCrossCountrySkiing))?.sumQuantity()?.doubleValue(for: .meter()),
               skiDist > 0 {
                return skiDist
            }
            if let walkDist = hk.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()),
               walkDist > 0 {
                return walkDist
            }
        }
        if sport.isSwim,
           let swimDist = hk.statistics(for: HKQuantityType(.distanceSwimming))?.sumQuantity()?.doubleValue(for: .meter()),
           swimDist > 0 {
            return swimDist
        }
        if let legacy = hk.totalDistance?.doubleValue(for: .meter()), legacy > 0 {
            return legacy
        }
        return nil
    }

    private func extractWorkoutEvents(from hk: HKWorkout) -> [WorkoutEvent] {
        guard let hkEvents = hk.workoutEvents, !hkEvents.isEmpty else { return [] }
        let sorted = hkEvents.sorted { $0.dateInterval.start < $1.dateInterval.start }
        var result: [WorkoutEvent] = []
        var openPauseStart: Date?

        for ev in sorted {
            switch ev.type {
            case .pause:
                if openPauseStart == nil { openPauseStart = ev.dateInterval.start }
            case .resume:
                if let pauseStart = openPauseStart {
                    let s = max(0, pauseStart.timeIntervalSince(hk.startDate))
                    let e = max(s, ev.dateInterval.start.timeIntervalSince(hk.startDate))
                    if e > s {
                        result.append(WorkoutEvent(workoutID: hk.uuid, eventType: .pause, startOffsetSec: s, endOffsetSec: e))
                    }
                    openPauseStart = nil
                }
            case .lap:
                let s = max(0, ev.dateInterval.start.timeIntervalSince(hk.startDate))
                let e = max(s, ev.dateInterval.end.timeIntervalSince(hk.startDate))
                result.append(WorkoutEvent(workoutID: hk.uuid, eventType: .lap, startOffsetSec: s, endOffsetSec: e))
            case .segment:
                let s = max(0, ev.dateInterval.start.timeIntervalSince(hk.startDate))
                let e = max(s, ev.dateInterval.end.timeIntervalSince(hk.startDate))
                result.append(WorkoutEvent(workoutID: hk.uuid, eventType: .segment, startOffsetSec: s, endOffsetSec: e))
            default:
                break
            }
        }

        if let openPauseStart {
            let s = max(0, openPauseStart.timeIntervalSince(hk.startDate))
            let e = max(s, hk.endDate.timeIntervalSince(hk.startDate))
            if e > s {
                result.append(WorkoutEvent(workoutID: hk.uuid, eventType: .pause, startOffsetSec: s, endOffsetSec: e))
            }
        }
        return result
    }

    private func mapSport(_ hk: HKWorkout) -> SportType {
        switch hk.workoutActivityType {
        case .crossCountrySkiing:
            return detectSkiStyleFromMetadata(hk.metadata) ?? .skiSkate
        case .snowSports, .downhillSkiing, .skatingSports:
            return detectSkiStyleFromMetadata(hk.metadata) ?? .skiSkate
        case .swimming:
            let loc = hk.metadata?[HKMetadataKeySwimmingLocationType] as? Int
            return (loc == HKWorkoutSwimmingLocationType.openWater.rawValue) ? .swimOpenWater : .swimPool
        case .running: return .running
        case .walking: return .walking
        case .traditionalStrengthTraining, .functionalStrengthTraining: return .strength
        case .cycling: return .cycling
        case .other:
            // Garmin Connect иногда пишет лыжные тренировки как .other, но оставляет название в metadata
            if let skiFromMeta = detectSkiStyleFromMetadata(hk.metadata) {
                return skiFromMeta
            }
            if #available(iOS 18.0, *),
               let skiDist = hk.statistics(for: HKQuantityType(.distanceCrossCountrySkiing))?.sumQuantity()?.doubleValue(for: .meter()),
               skiDist > 0 {
                return .skiSkate
            }
            return .other
        default:
            return detectSkiStyleFromMetadata(hk.metadata) ?? .other
        }
    }

    private func detectSkiStyleFromMetadata(_ metadata: [String: Any]?) -> SportType? {
        guard let metadata, !metadata.isEmpty else { return nil }
        let combined = metadata.values
            .compactMap { $0 as? String }
            .joined(separator: " ")
            .lowercased()
        guard !combined.isEmpty else { return nil }

        let isClassic = combined.contains("classic") || combined.contains("классик")
        let isSkate = combined.contains("skate") || combined.contains("конёк") || combined.contains("конек")
        let isSki = combined.contains("ski")
            || combined.contains("лыж")
            || combined.contains("cross country")
            || combined.contains("xc_")
            || combined.contains("nordic")

        if isClassic { return .skiClassic }
        if isSkate && isSki { return .skiSkate }
        if isSki { return .skiSkate }
        return nil
    }

    private func fetchWorkouts(predicate: NSPredicate) async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
    }

    private func fetchHeartRatePoints(for workout: HKWorkout) async throws -> [HRPoint] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        let linked = try await fetchQuantitySamples(
            type: HKQuantityType(.heartRate),
            predicate: HKQuery.predicateForObjects(from: workout)
        )
        let samples: [HKQuantitySample]
        if linked.count >= 3 {
            samples = linked
        } else {
            let timePred = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate, options: .strictStartDate)
            samples = try await fetchQuantitySamples(type: HKQuantityType(.heartRate), predicate: timePred)
        }
        return samples.map {
            HRPoint(offsetSec: $0.startDate.timeIntervalSince(workout.startDate), bpm: $0.quantity.doubleValue(for: unit))
        }
    }

    private func fetchGPSPoints(for workout: HKWorkout) async throws -> [GPSPoint] {
        let routePredicate = HKQuery.predicateForObjects(from: workout)
        let routes: [HKWorkoutRoute] = try await withCheckedThrowingContinuation { cont in
            let query = HKSampleQuery(sampleType: HKSeriesType.workoutRoute(), predicate: routePredicate, limit: 10, sortDescriptors: nil) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKWorkoutRoute]) ?? [])
            }
            store.execute(query)
        }

        var allLocations: [CLLocation] = []
        for route in routes {
            let locs: [CLLocation] = try await withCheckedThrowingContinuation { cont in
                var batch: [CLLocation] = []
                let q = HKWorkoutRouteQuery(route: route) { _, locations, done, error in
                    if let error { cont.resume(throwing: error); return }
                    if let locations { batch.append(contentsOf: locations) }
                    if done { cont.resume(returning: batch) }
                }
                store.execute(q)
            }
            allLocations.append(contentsOf: locs)
        }

        return allLocations.sorted { $0.timestamp < $1.timestamp }.map { loc in
            GPSPoint(
                offsetSec: loc.timestamp.timeIntervalSince(workout.startDate),
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                altitudeMeters: loc.altitude,
                speedMps: max(0, loc.speed),
                horizontalAccuracy: loc.horizontalAccuracy,
                verticalAccuracy: loc.verticalAccuracy
            )
        }
    }

    private func fetchSwimLaps(for workout: HKWorkout, poolLength: Double?) async throws -> [SwimLap] {
        let predicate = HKQuery.predicateForObjects(from: workout)
        let distSamples = try await fetchQuantitySamples(type: HKQuantityType(.distanceSwimming), predicate: predicate)
        let strokeSamples = try await fetchQuantitySamples(type: HKQuantityType(.swimmingStrokeCount), predicate: predicate)

        var usedStrokeUUIDs = Set<UUID>()
        var laps: [SwimLap] = []

        for (idx, sample) in distSamples.enumerated() {
            let rawDist = sample.quantity.doubleValue(for: .meter())
            guard let dist = rawDist > 0 ? rawDist : poolLength, dist > 0 else { continue }
            let dur = sample.endDate.timeIntervalSince(sample.startDate)
            guard dur > 1.0 else { continue }

            let matchedStroke = strokeSamples
                .filter { !usedStrokeUUIDs.contains($0.uuid) }
                .compactMap { s -> (HKQuantitySample, Double)? in
                    let overlap = min(s.endDate, sample.endDate).timeIntervalSince(max(s.startDate, sample.startDate))
                    return overlap > 0 ? (s, overlap) : nil
                }
                .max(by: { $0.1 < $1.1 })?.0

            var strokes: Int? = nil
            if let matchedStroke {
                usedStrokeUUIDs.insert(matchedStroke.uuid)
                strokes = Int(matchedStroke.quantity.doubleValue(for: .count()).rounded())
            }

            let styleRaw = sample.metadata?[HKMetadataKeySwimmingStrokeStyle] as? Int
            let style = mapStrokeStyle(styleRaw)

            let restAfter: Double
            if idx + 1 < distSamples.count {
                restAfter = max(0, distSamples[idx + 1].startDate.timeIntervalSince(sample.endDate))
            } else {
                restAfter = 0
            }

            laps.append(SwimLap(
                workoutID: workout.uuid,
                lapIndex: laps.count,
                startOffsetSec: sample.startDate.timeIntervalSince(workout.startDate),
                distanceMeters: dist,
                durationSec: dur,
                restAfterSec: restAfter > 3 ? restAfter : 0,
                strokeCount: strokes,
                strokeStyle: style
            ))
        }
        return laps
    }

    private func mapStrokeStyle(_ raw: Int?) -> SwimStrokeStyle {
        guard let raw, let style = HKSwimmingStrokeStyle(rawValue: raw) else { return .unknown }
        switch style {
        case .freestyle: return .freestyle
        case .breaststroke: return .breaststroke
        case .backstroke: return .backstroke
        case .butterfly: return .butterfly
        case .mixed: return .mixed
        case .kickboard: return .kickboard
        default: return .unknown
        }
    }

    private func importBiometrics(startDate: Date, endDate: Date = Date(), warnings: inout [String]) async throws {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        let calendar = Calendar.current
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone

        var byDay: [String: DailyBiometrics] = [:]
        func ensureDay(_ key: String) -> DailyBiometrics {
            byDay[key] ?? DailyBiometrics(dateKey: key)
        }

        // 1. Сначала сон, чтобы фильтровать ночные HRV / дыхание строго по интервалам сна
        var mergedSleep: [DateInterval] = []
        do {
            let sleepSamples = try await fetchCategorySamples(type: HKCategoryType(.sleepAnalysis), predicate: predicate)
            let asleepValues: Set<Int> = [
                HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                HKCategoryValueSleepAnalysis.asleepREM.rawValue,
                HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
            ]
            let asleepIntervals = sleepSamples
                .filter { asleepValues.contains($0.value) && $0.endDate > $0.startDate }
                .map { DateInterval(start: $0.startDate, end: $0.endDate) }
            mergedSleep = Self.mergeOverlappingIntervals(asleepIntervals)

            var sleepTotalsByDay: [String: Double] = [:]
            for interval in mergedSleep {
                let key = df.string(from: interval.end)
                sleepTotalsByDay[key, default: 0] += interval.duration / 60.0
            }
            for (key, mins) in sleepTotalsByDay {
                var b = ensureDay(key)
                b.sleepTotalMinutes = mins
                byDay[key] = b
            }
        } catch {
            warnings.append("Sleep: \(error.localizedDescription)")
        }

        func isDuringSleep(_ date: Date) -> Bool {
            mergedSleep.contains { $0.contains(date) }
        }

        // 2. Пульс покоя (RHR)
        do {
            let rhrSamples = try await fetchQuantitySamples(type: HKQuantityType(.restingHeartRate), predicate: predicate)
            let bpmUnit = HKUnit.count().unitDivided(by: .minute())
            for s in rhrSamples {
                let key = df.string(from: s.startDate)
                var b = ensureDay(key)
                b.restingHeartRateBpm = s.quantity.doubleValue(for: bpmUnit)
                byDay[key] = b
            }
        } catch {
            warnings.append("RHR: \(error.localizedDescription)")
        }

        // 3. Нативный HRV RMSSD (watchOS 27 / iOS 27), строго во сне (или до 9:00 если сон не записан)
        if #available(iOS 27.0, *) {
            do {
                let rmssdSamples = try await fetchQuantitySamples(type: HKQuantityType(.heartRateVariabilityRMSSD), predicate: predicate)
                let msUnit = HKUnit.secondUnit(with: .milli)
                var sleepBuckets: [String: [Double]] = [:]
                var fallbackBuckets: [String: [Double]] = [:]
                for s in rmssdSamples {
                    let key = df.string(from: s.startDate)
                    let val = s.quantity.doubleValue(for: msUnit)
                    if isDuringSleep(s.startDate) {
                        sleepBuckets[key, default: []].append(val)
                    } else if calendar.component(.hour, from: s.startDate) < 9 {
                        fallbackBuckets[key, default: []].append(val)
                    }
                }
                for key in Set(sleepBuckets.keys).union(fallbackBuckets.keys) {
                    if let vals = sleepBuckets[key] ?? fallbackBuckets[key], !vals.isEmpty {
                        var b = ensureDay(key)
                        b.hrvRMSSDMs = Self.median(vals)
                        byDay[key] = b
                    }
                }
            } catch {
                warnings.append("RMSSD: \(error.localizedDescription)")
            }
        }

        // 4. HRV SDNN (во сне, для обратной совместимости со старыми датами)
        do {
            let hrvSamples = try await fetchQuantitySamples(type: HKQuantityType(.heartRateVariabilitySDNN), predicate: predicate)
            let msUnit = HKUnit.secondUnit(with: .milli)
            var sleepBuckets: [String: [Double]] = [:]
            var nightBuckets: [String: [Double]] = [:]
            var allBuckets: [String: [Double]] = [:]
            for s in hrvSamples {
                let key = df.string(from: s.startDate)
                let val = s.quantity.doubleValue(for: msUnit)
                allBuckets[key, default: []].append(val)
                if isDuringSleep(s.startDate) {
                    sleepBuckets[key, default: []].append(val)
                } else if calendar.component(.hour, from: s.startDate) < 9 {
                    nightBuckets[key, default: []].append(val)
                }
            }
            for (key, allVals) in allBuckets {
                let preferred = sleepBuckets[key] ?? nightBuckets[key] ?? allVals
                var b = ensureDay(key)
                b.hrvSDNNMs = Self.median(preferred)
                byDay[key] = b
            }
        } catch {
            warnings.append("HRV: \(error.localizedDescription)")
        }

        // 5. Частота дыхания во сне
        do {
            let respSamples = try await fetchQuantitySamples(type: HKQuantityType(.respiratoryRate), predicate: predicate)
            let unit = HKUnit.count().unitDivided(by: .minute())
            var sleepResp: [String: [Double]] = [:]
            var allResp: [String: [Double]] = [:]
            for s in respSamples {
                let key = df.string(from: s.startDate)
                let val = s.quantity.doubleValue(for: unit)
                guard val >= 6 && val <= 40 else { continue }
                allResp[key, default: []].append(val)
                if isDuringSleep(s.startDate) || calendar.component(.hour, from: s.startDate) < 9 {
                    sleepResp[key, default: []].append(val)
                }
            }
            for (key, allVals) in allResp {
                let chosen = sleepResp[key] ?? allVals
                if !chosen.isEmpty {
                    var b = ensureDay(key)
                    b.respiratoryRate = Self.median(chosen)
                    byDay[key] = b
                }
            }
        } catch {
            warnings.append("RespRate: \(error.localizedDescription)")
        }

        // 6. Температура запястья во сне (отклонение от личной 30-дневной медианы)
        do {
            let tempStart = Calendar.current.date(byAdding: .day, value: -35, to: startDate) ?? startDate
            let tempPred = HKQuery.predicateForSamples(withStart: tempStart, end: endDate, options: .strictStartDate)
            let tempSamples = try await fetchQuantitySamples(type: HKQuantityType(.appleSleepingWristTemperature), predicate: tempPred)
            let cUnit = HKUnit.degreeCelsius()
            let sortedTemps = tempSamples.sorted { $0.endDate < $1.endDate }
            var historyTemps: [Double] = []
            for s in sortedTemps {
                let val = s.quantity.doubleValue(for: cUnit)
                if s.endDate >= startDate, historyTemps.count >= 4 {
                    let base = Self.median(historyTemps)
                    let key = df.string(from: s.endDate)
                    var b = ensureDay(key)
                    b.wristTempDeltaC = val - base
                    byDay[key] = b
                }
                historyTemps.append(val)
                if historyTemps.count > 30 { historyTemps.removeFirst() }
            }
        } catch {
            warnings.append("WristTemp: \(error.localizedDescription)")
        }

        // 7. VO2 Max
        do {
            let vo2Samples = try await fetchQuantitySamples(type: HKQuantityType(.vo2Max), predicate: predicate)
            let vo2Unit = HKUnit(from: "ml/kg*min")
            for s in vo2Samples {
                let key = df.string(from: s.startDate)
                var b = ensureDay(key)
                b.vo2Max = s.quantity.doubleValue(for: vo2Unit)
                byDay[key] = b
            }
        } catch {
            warnings.append("VO2Max: \(error.localizedDescription)")
        }

        try repository.db.transaction {
            for bio in byDay.values {
                try repository.upsertDailyBiometrics(bio)
            }
        }
    }

    /// Импорт записей ЭКГ Apple Watch (Lead I) + сырого напряжения и автоанализа R-R интервалов.
    public func importECGRecordings(daysBack: Int = 90, warnings: inout [String]) async {
        let start = Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? .distantPast
        let pred = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        do {
            let ecgSamples = try await fetchECGSamples(predicate: pred, limit: 20)
            let bpmUnit = HKUnit.count().unitDivided(by: .minute())
            for sample in ecgSamples {
                // Не перечитываем сырой сигнал, если запись уже есть в БД
                if (try? repository.fetchECGRecording(id: sample.uuid)) != nil { continue }

                let voltages = (try? await fetchECGVoltages(for: sample)) ?? []
                let hz = sample.samplingFrequency?.doubleValue(for: .hertz()) ?? 512.0
                let rr = ECGAnalyzer.analyze(voltages: voltages, samplingHz: hz)

                let cls: String = {
                    switch sample.classification {
                    case .sinusRhythm: return "sinusRhythm"
                    case .atrialFibrillation: return "atrialFibrillation"
                    case .inconclusiveLowHeartRate: return "inconclusiveLowHeartRate"
                    case .inconclusiveHighHeartRate: return "inconclusiveHighHeartRate"
                    case .inconclusivePoorReading: return "inconclusivePoorReading"
                    case .inconclusiveOther: return "inconclusiveOther"
                    default: return "notSet"
                    }
                }()

                let rec = ECGRecording(
                    id: sample.uuid,
                    startDate: sample.startDate,
                    durationSec: sample.endDate.timeIntervalSince(sample.startDate),
                    classification: cls,
                    avgHeartRateBpm: sample.averageHeartRate?.doubleValue(for: bpmUnit),
                    samplingFrequencyHz: hz,
                    symptoms: sample.symptomsStatus == .present ? ["Отмечены симптомы на часах"] : [],
                    voltageMicrovolts: voltages,
                    rrSummary: rr,
                    updatedAt: Date()
                )
                try? repository.upsertECGRecording(rec)
            }
        } catch {
            warnings.append("ECG: \(error.localizedDescription)")
        }
    }

    private func fetchECGSamples(predicate: NSPredicate?, limit: Int) async throws -> [HKElectrocardiogram] {
        try await withCheckedThrowingContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let q = HKSampleQuery(
                sampleType: HKObjectType.electrocardiogramType(),
                predicate: predicate,
                limit: limit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKElectrocardiogram]) ?? [])
            }
            store.execute(q)
        }
    }

    private func fetchECGVoltages(for ecg: HKElectrocardiogram) async throws -> [Float] {
        try await withCheckedThrowingContinuation { cont in
            var values: [Float] = []
            values.reserveCapacity(ecg.numberOfVoltageMeasurements)
            let uvUnit = HKUnit.voltUnit(with: .micro)
            let q = HKElectrocardiogramQuery(ecg) { _, result in
                switch result {
                case .measurement(let m):
                    if let qVal = m.quantity(for: .appleWatchSimilarToLeadI) {
                        values.append(Float(qVal.doubleValue(for: uvUnit)))
                    }
                case .done:
                    cont.resume(returning: values)
                case .error(let err):
                    cont.resume(throwing: err)
                @unknown default:
                    break
                }
            }
            store.execute(q)
        }
    }

    /// Импорт возраста, пола, роста (см) и последнего веса (кг) из Apple Health без перезаписи пустыми значениями.
    public func importAthleteBodyProfile() async {
        guard var profile = try? repository.fetchAthleteProfile() else { return }
        var changed = false

        if let dobComponents = try? store.dateOfBirthComponents(),
           let dob = Calendar.current.date(from: dobComponents) {
            if profile.birthDate != dob {
                profile.birthDate = dob
                changed = true
            }
        }

        if let sexObj = try? store.biologicalSex() {
            let mapped: BiologicalSex? = {
                switch sexObj.biologicalSex {
                case .male: return .male
                case .female: return .female
                case .other: return .other
                default: return nil
                }
            }()
            if let mapped, profile.biologicalSex != mapped {
                profile.biologicalSex = mapped
                changed = true
            }
        }

        if let latestHeight = try? await fetchMostRecentQuantitySample(type: HKQuantityType(.height)) {
            let cm = latestHeight.quantity.doubleValue(for: .meterUnit(with: .centi))
            if cm > 80 && cm < 250 {
                profile.heightCm = cm
                changed = true
            }
        }

        if let latestWeight = try? await fetchMostRecentQuantitySample(type: HKQuantityType(.bodyMass)) {
            let kg = latestWeight.quantity.doubleValue(for: .gramUnit(with: .kilo))
            if kg > 30 && kg < 250 {
                profile.weightKg = kg
                profile.weightUpdatedAt = latestWeight.startDate
                changed = true
            }
        }

        if changed {
            profile.updatedAt = Date()
            try? repository.saveAthleteProfile(profile)
        }
    }

    private func fetchMostRecentQuantitySample(type: HKQuantityType) async throws -> HKQuantitySample? {
        try await withCheckedThrowingContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKQuantitySample])?.first)
            }
            store.execute(q)
        }
    }

    public static func mergeOverlappingIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted { $0.start < $1.start }
        var merged: [DateInterval] = [sorted[0]]
        for next in sorted.dropFirst() {
            let last = merged[merged.count - 1]
            if next.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, next.end))
            } else {
                merged.append(next)
            }
        }
        return merged
    }

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        let mid = s.count / 2
        if s.count % 2 == 0 {
            return (s[mid - 1] + s[mid]) / 2.0
        }
        return s[mid]
    }

    private func fetchQuantitySamples(type: HKQuantityType, predicate: NSPredicate) async throws -> [HKQuantitySample] {
        try await withCheckedThrowingContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(q)
        }
    }

    private func fetchCategorySamples(type: HKCategoryType, predicate: NSPredicate) async throws -> [HKCategorySample] {
        try await withCheckedThrowingContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                cont.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(q)
        }
    }
}
#endif
