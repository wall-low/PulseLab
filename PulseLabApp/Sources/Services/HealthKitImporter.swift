#if os(iOS)
import Foundation
import HealthKit
import CoreLocation
import PulseLabCore

public struct HealthKitImportReport: Sendable {
    public let importedWorkouts: Int
    public let warnings: [String]
}

/// Импортёр тренировок, событий пауз/кругов, GPS-маршрутов, пульса, плавания и биометрии из Apple Health.
public final class HealthKitImporter: @unchecked Sendable {
    private let store = HKHealthStore()
    private let repository: PulseLabRepository

    public init(repository: PulseLabRepository) {
        self.repository = repository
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
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.swimmingStrokeCount),
            HKCategoryType(.sleepAnalysis)
        ]

        if #available(iOS 18.0, *) {
            readTypes.insert(HKQuantityType(.distanceCrossCountrySkiing))
            readTypes.insert(HKQuantityType(.crossCountrySkiingSpeed))
        }

        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    public func importRecentData(daysBack: Int = 90) async throws -> HealthKitImportReport {
        let startDate = Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? .distantPast
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: Date(), options: .strictStartDate)

        var warnings: [String] = []
        let hkWorkouts = try await fetchWorkouts(predicate: predicate)

        for hk in hkWorkouts {
            let sport = mapSport(hk)
            let poolLen = (hk.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
            let elevGain = (hk.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
            let elevLoss = (hk.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity)?.doubleValue(for: .meter())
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
                poolLengthMeters: poolLen,
                sourceApp: hk.sourceRevision.source.name,
                updatedAt: hk.endDate
            )
            try repository.upsertWorkout(workout)

            if !events.isEmpty {
                try repository.replaceWorkoutEvents(workoutID: hk.uuid, events: events)
            }

            if !gpsPoints.isEmpty || !hrPoints.isEmpty {
                // Не затирает motionSummaryJSON благодаря COALESCE в saveTrack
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

            // Best-effort автозагрузка погоды для лыжных тренировок по первой GPS-точке (если нет в БД и есть интернет)
            if sport.isSki,
               let firstGPS = gpsPoints.first,
               (try? repository.fetchWorkoutWeather(workoutID: hk.uuid)) == nil {
                if let weather = try? await OpenMeteoWeatherService.fetchWorkoutWeather(
                    workoutID: hk.uuid,
                    latitude: firstGPS.latitude,
                    longitude: firstGPS.longitude,
                    date: hk.startDate
                ) {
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
                            try? repository.upsertWorkout(saved)
                        }
                    }
                }
            }
        }

        try await importBiometrics(startDate: startDate)
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())

        return HealthKitImportReport(importedWorkouts: hkWorkouts.count, warnings: warnings)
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
                if openPauseStart == nil {
                    openPauseStart = ev.dateInterval.start
                }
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
            return .skiSkate
        case .swimming:
            let loc = hk.metadata?[HKMetadataKeySwimmingLocationType] as? Int
            return (loc == HKWorkoutSwimmingLocationType.openWater.rawValue) ? .swimOpenWater : .swimPool
        case .running:
            return .running
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return .strength
        case .cycling:
            return .cycling
        default:
            return .other
        }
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

    /// Сначала пробуем связанный HR (predicateForObjects(from: workout)), fallback – по интервалу времени тренировки.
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

    /// Сопоставление плавательных отрезков с гребками по перекрытию интервалов (без повторного использования семпла).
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

            // Ищем семпл гребков с максимальным перекрытием по времени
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

    private func importBiometrics(startDate: Date) async throws {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: Date(), options: .strictStartDate)
        let calendar = Calendar.current
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone

        var byDay: [String: DailyBiometrics] = [:]
        func ensureDay(_ key: String) -> DailyBiometrics {
            byDay[key] ?? DailyBiometrics(dateKey: key)
        }

        // Пульс покоя
        let rhrSamples = (try? await fetchQuantitySamples(type: HKQuantityType(.restingHeartRate), predicate: predicate)) ?? []
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        for s in rhrSamples {
            let key = df.string(from: s.startDate)
            var b = ensureDay(key)
            b.restingHeartRateBpm = s.quantity.doubleValue(for: bpmUnit)
            byDay[key] = b
        }

        // HRV (SDNN): берём медиану ночных/утренних замеров (00:00–09:00), иначе медиану дня
        let hrvSamples = (try? await fetchQuantitySamples(type: HKQuantityType(.heartRateVariabilitySDNN), predicate: predicate)) ?? []
        let msUnit = HKUnit.secondUnit(with: .milli)
        var hrvNightBuckets: [String: [Double]] = [:]
        var hrvAllBuckets: [String: [Double]] = [:]
        for s in hrvSamples {
            let key = df.string(from: s.startDate)
            let val = s.quantity.doubleValue(for: msUnit)
            hrvAllBuckets[key, default: []].append(val)
            let hour = calendar.component(.hour, from: s.startDate)
            if hour < 9 {
                hrvNightBuckets[key, default: []].append(val)
            }
        }
        for (key, allVals) in hrvAllBuckets {
            let preferred = hrvNightBuckets[key] ?? allVals
            var b = ensureDay(key)
            b.hrvSDNNMs = Self.median(preferred)
            byDay[key] = b
        }

        // VO2 Max
        let vo2Samples = (try? await fetchQuantitySamples(type: HKQuantityType(.vo2Max), predicate: predicate)) ?? []
        let vo2Unit = HKUnit(from: "ml/kg*min")
        for s in vo2Samples {
            let key = df.string(from: s.startDate)
            var b = ensureDay(key)
            b.vo2Max = s.quantity.doubleValue(for: vo2Unit)
            byDay[key] = b
        }

        // Сон: сливаем перекрывающиеся интервалы (чтобы Watch + iPhone / сторонние приложения не удваивали сон!)
        let sleepSamples = (try? await fetchCategorySamples(type: HKCategoryType(.sleepAnalysis), predicate: predicate)) ?? []
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
        ]
        let asleepIntervals = sleepSamples
            .filter { asleepValues.contains($0.value) && $0.endDate > $0.startDate }
            .map { DateInterval(start: $0.startDate, end: $0.endDate) }
        let mergedSleep = Self.mergeOverlappingIntervals(asleepIntervals)

        var sleepTotalsByDay: [String: Double] = [:]
        for interval in mergedSleep {
            // Привязываем ночной сон к дню пробуждения (endDate), но если интервал переходит через полночь – суммируем к утру
            let key = df.string(from: interval.end)
            sleepTotalsByDay[key, default: 0] += interval.duration / 60.0
        }
        for (key, mins) in sleepTotalsByDay {
            var b = ensureDay(key)
            b.sleepTotalMinutes = mins
            byDay[key] = b
        }

        for bio in byDay.values {
            try repository.upsertDailyBiometrics(bio)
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
