import Foundation

public struct PeriodSummary: Codable, Sendable {
    public let periodLabel: String
    public let workoutCount: Int
    public let totalDurationSec: Double
    public let totalDistanceMeters: Double
    public let totalElevationGainMeters: Double
    public let totalTrimp: Double
    public let avgHeartRate: Double?
    public let avgSkiSEI: Double?
    public let avgSwimSwolf: Double?
    public let avgSwimPace100mSec: Double?
}

public struct PeriodComparison: Codable, Sendable {
    public let periodA: PeriodSummary
    public let periodB: PeriodSummary
    public let distanceDeltaPercent: Double?
    public let trimpDeltaPercent: Double?
    public let seiDeltaPercent: Double?
    public let swolfDeltaPercent: Double?
}

/// Оркестратор расчётов: атомарно пересчитывает Ski / Swim / Performance метрики и сохраняет их в БД.
public enum AnalysisOrchestrator {
    public static func analyzeWorkout(id: UUID, repository: PulseLabRepository) throws {
        try repository.db.transaction {
            guard var workout = try repository.fetchWorkout(id: id) else { return }
            let profile = try repository.fetchAthleteProfile()
            var track = try repository.fetchTrack(workoutID: id)
            let events = try repository.fetchWorkoutEvents(workoutID: id)

            // Подтягиваем Watch-аннотации (вид лыж, условия снега, CoreMotion summary), если они приходили отдельно
            if let ann = try repository.fetchWatchAnnotation(workoutID: id) {
                if let watchSport = ann.sportType, workout.userUpdatedAt == nil {
                    workout.sportType = watchSport
                }
                if workout.snowCondition == nil, let watchSnow = ann.snowCondition {
                    workout.snowCondition = watchSnow
                }
                if let motionJSON = ann.motionSummaryJSON {
                    var updatedTrack = track ?? WorkoutTrack(workoutID: id)
                    if updatedTrack.motionSummaryJSON != motionJSON {
                        updatedTrack.motionSummaryJSON = motionJSON
                        updatedTrack.updatedAt = max(updatedTrack.updatedAt, ann.updatedAt)
                        try repository.saveTrack(updatedTrack)
                        track = updatedTrack
                    }
                }
            }

            let hrPoints = track?.hrPoints ?? []

            // 1. TRIMP (не затирает существующий, если HR и RPE отсутствуют)
            if let computedTrimp = PerformanceEngine.calculateTRIMP(
                hrPoints: hrPoints,
                durationSec: workout.durationSec,
                avgHeartRate: workout.avgHeartRate,
                rpe: workout.rpe,
                events: events,
                profile: profile
            ) {
                workout.trimp = computedTrimp
            }

            // 2. Лыжный анализ (полный по GPS или базовый по дистанции/пульсу, если GPS-трек не записан)
            if workout.sportType.isSki {
                if let gps = track?.gpsPoints, gps.count >= 2,
                   let skiResult = SkiEngine.analyze(workoutID: id, gpsPoints: gps, hrPoints: hrPoints, events: events) {
                    workout.movingDurationSec = skiResult.movingDurationSec
                    if workout.distanceMeters == nil || (workout.distanceMeters ?? 0) < 50 {
                        workout.distanceMeters = skiResult.movingDistanceMeters
                    }
                    workout.elevationGainMeters = skiResult.elevationGainMeters
                    workout.elevationLossMeters = skiResult.elevationLossMeters
                    workout.calcVersion = AlgorithmVersion.ski
                    try repository.replaceSegments(workoutID: id, segments: skiResult.segments)
                    try repository.saveSkiMetrics(skiResult.metrics)
                } else if let dist = workout.distanceMeters, dist >= 500, workout.durationSec >= 120 {
                    let activeDur = workout.movingDurationSec ?? workout.durationSec
                    let avgSpeed = dist / max(1.0, activeDur)
                    let sei: Double? = workout.avgHeartRate.flatMap { hr in
                        hr > 40 ? (avgSpeed * 60.0) / hr : nil
                    }
                    let summaryMetrics = SkiMetrics(
                        workoutID: id,
                        avgSpeedMps: avgSpeed,
                        maxSpeedMps: 0,
                        gradeAdjustedSpeedMps: avgSpeed,
                        sei: sei,
                        isEstimatedWithoutGPS: true,
                        calcVersion: AlgorithmVersion.ski
                    )
                    workout.calcVersion = AlgorithmVersion.ski
                    try repository.replaceSegments(workoutID: id, segments: [])
                    try repository.saveSkiMetrics(summaryMetrics)
                } else {
                    try repository.clearSkiDerivedData(workoutID: id)
                }
            }

            // 3. Плавательный анализ
            if workout.sportType.isSwim {
                let laps = try repository.fetchSwimLaps(workoutID: id)
                let (swimMetrics, enrichedLaps) = SwimEngine.analyze(
                    workoutID: id,
                    poolLengthMeters: workout.poolLengthMeters,
                    laps: laps
                )
                workout.movingDurationSec = swimMetrics.activeSwimSec
                workout.calcVersion = AlgorithmVersion.swim
                try repository.replaceSwimLaps(workoutID: id, laps: enrichedLaps)
                try repository.saveSwimMetrics(swimMetrics)
            }

            // Не трогаем userUpdatedAt при пересчёте алгоритмов
            try repository.upsertWorkout(workout)
        }
    }

    public static func recomputePerformanceHistory(repository: PulseLabRepository, through endDay: Date? = Date()) throws {
        let initialWorkouts = try repository.fetchWorkouts(limit: 10_000)
        // Автодосчёт базовых SkiMetrics для лыжных тренировок без кэша метрик (например, после синка или обновления движка)
        for w in initialWorkouts where w.sportType.isSki && (w.distanceMeters ?? 0) >= 500 && w.durationSec >= 120 {
            if (try? repository.fetchSkiMetrics(workoutID: w.id)) == nil {
                try? analyzeWorkout(id: w.id, repository: repository)
            }
        }
        let workouts = try repository.fetchWorkouts(limit: 10_000)
        let biometrics = try repository.fetchDailyBiometrics(limitDays: 2_000)
        let series = PerformanceEngine.computeDailyPerformanceSeries(
            workouts: workouts,
            biometrics: biometrics,
            through: endDay
        )
        try repository.upsertDailyPerformance(series)
    }

    public static func comparePeriods(
        repository: PulseLabRepository,
        sport: SportType?,
        labelA: String,
        rangeA: ClosedRange<Date>,
        labelB: String,
        rangeB: ClosedRange<Date>
    ) throws -> PeriodComparison {
        let summaryA = try buildSummary(repository: repository, sport: sport, label: labelA, range: rangeA)
        let summaryB = try buildSummary(repository: repository, sport: sport, label: labelB, range: rangeB)

        func pctDelta(_ a: Double?, _ b: Double?) -> Double? {
            guard let a, let b, a > 0 else { return nil }
            return ((b - a) / a) * 100.0
        }

        return PeriodComparison(
            periodA: summaryA,
            periodB: summaryB,
            distanceDeltaPercent: pctDelta(summaryA.totalDistanceMeters, summaryB.totalDistanceMeters),
            trimpDeltaPercent: pctDelta(summaryA.totalTrimp, summaryB.totalTrimp),
            seiDeltaPercent: pctDelta(summaryA.avgSkiSEI, summaryB.avgSkiSEI),
            swolfDeltaPercent: pctDelta(summaryA.avgSwimSwolf, summaryB.avgSwimSwolf)
        )
    }

    private static func buildSummary(
        repository: PulseLabRepository,
        sport: SportType?,
        label: String,
        range: ClosedRange<Date>
    ) throws -> PeriodSummary {
        let workouts = try repository.fetchWorkouts(sport: sport, from: range.lowerBound, to: range.upperBound, limit: 1000)
        let totalDur = workouts.reduce(0.0) { $0 + $1.durationSec }
        let totalDist = workouts.reduce(0.0) { $0 + ($1.distanceMeters ?? 0) }
        let totalElev = workouts.reduce(0.0) { $0 + ($1.elevationGainMeters ?? 0) }
        let totalTrimp = workouts.reduce(0.0) { $0 + ($1.trimp ?? 0) }

        let hrs = workouts.compactMap(\.avgHeartRate)
        let avgHR = hrs.isEmpty ? nil : hrs.reduce(0, +) / Double(hrs.count)

        var seis: [Double] = []
        var swolfs: [Double] = []
        var swimPaces: [Double] = []
        for w in workouts {
            if w.sportType.isSki, let m = try repository.fetchSkiMetrics(workoutID: w.id), let sei = m.sei {
                seis.append(sei)
            }
            if w.sportType.isSwim, let m = try repository.fetchSwimMetrics(workoutID: w.id) {
                if let sw = m.avgSwolf { swolfs.append(sw) }
                if let p = m.avgPacePer100mSec { swimPaces.append(p) }
            }
        }

        return PeriodSummary(
            periodLabel: label,
            workoutCount: workouts.count,
            totalDurationSec: totalDur,
            totalDistanceMeters: totalDist,
            totalElevationGainMeters: totalElev,
            totalTrimp: totalTrimp,
            avgHeartRate: avgHR,
            avgSkiSEI: seis.isEmpty ? nil : seis.reduce(0, +) / Double(seis.count),
            avgSwimSwolf: swolfs.isEmpty ? nil : swolfs.reduce(0, +) / Double(swolfs.count),
            avgSwimPace100mSec: swimPaces.isEmpty ? nil : swimPaces.reduce(0, +) / Double(swimPaces.count)
        )
    }
}
