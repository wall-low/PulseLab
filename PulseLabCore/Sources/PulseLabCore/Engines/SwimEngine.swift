import Foundation

public enum SwimEngine {
    /// Расчёт SWOLF для одного бассейна: время (сек) + кол-во гребков.
    public static func calculateSwolf(durationSec: Double, strokeCount: Int) -> Double {
        durationSec + Double(strokeCount)
    }

    /// Расчёт Critical Swim Speed (темп на 100 м в секундах) по тесту 400 м и 200 м.
    public static func calculateCSSPacePer100m(time400Sec: Double, time200Sec: Double) -> Double? {
        let delta = time400Sec - time200Sec
        guard delta > 10 else { return nil }
        let cssMps = 200.0 / delta
        return 100.0 / cssMps
    }

    /// Полный анализ плавательной тренировки по массиву отрезков/бассейнов.
    public static func analyze(
        workoutID: UUID,
        poolLengthMeters: Double?,
        laps rawLaps: [SwimLap]
    ) -> (metrics: SwimMetrics, enrichedLaps: [SwimLap]) {
        let enriched: [SwimLap] = rawLaps.map { lap in
            var copy = lap
            if copy.swolf == nil, let strokes = copy.strokeCount, copy.durationSec > 0 {
                copy.swolf = calculateSwolf(durationSec: copy.durationSec, strokeCount: strokes)
            }
            return copy
        }

        guard !enriched.isEmpty else {
            return (
                SwimMetrics(workoutID: workoutID, poolLengthMeters: poolLengthMeters),
                []
            )
        }

        let activeSwimSec = enriched.reduce(0.0) { $0 + $1.durationSec }
        let totalRestSec = enriched.reduce(0.0) { $0 + $1.restAfterSec }
        let totalDistance = enriched.reduce(0.0) { $0 + $1.distanceMeters }

        let avgPace100: Double? = (totalDistance > 0 && activeSwimSec > 0)
            ? (activeSwimSec / totalDistance) * 100.0
            : nil

        let lapPaces = enriched.compactMap(\.pacePer100mSec)
        let bestPace100 = lapPaces.min()

        let swolfs = enriched.compactMap(\.swolf)
        let avgSwolf = swolfs.isEmpty ? nil : swolfs.reduce(0, +) / Double(swolfs.count)

        let lapsWithStrokes = enriched.filter { ($0.strokeCount ?? 0) > 0 && $0.durationSec > 0 }
        let avgStrokeCount: Double? = lapsWithStrokes.isEmpty
            ? nil
            : Double(lapsWithStrokes.compactMap(\.strokeCount).reduce(0, +)) / Double(lapsWithStrokes.count)

        let avgStrokeRate: Double? = {
            guard !lapsWithStrokes.isEmpty else { return nil }
            let totalStrokes = Double(lapsWithStrokes.compactMap(\.strokeCount).reduce(0, +))
            let totalMin = lapsWithStrokes.reduce(0.0) { $0 + $1.durationSec } / 60.0
            return totalMin > 0 ? totalStrokes / totalMin : nil
        }()

        // Доминирующий стиль плавания
        let styleCounts = Dictionary(grouping: enriched, by: \.strokeStyle).mapValues(\.count)
        let dominantStyle = styleCounts.max(by: { $0.value < $1.value })?.key ?? .unknown

        // Стабильность темпа (CV%) по доминирующему стилю
        let mainStyleLaps = enriched.filter { $0.strokeStyle == dominantStyle }
        let mainPaces = mainStyleLaps.compactMap(\.pacePer100mSec)
        let paceCV: Double? = {
            guard mainPaces.count >= 4 else { return nil }
            let mean = mainPaces.reduce(0, +) / Double(mainPaces.count)
            guard mean > 0 else { return nil }
            let variance = mainPaces.reduce(0) { $0 + pow($1 - mean, 2) } / Double(mainPaces.count)
            return (sqrt(variance) / mean) * 100.0
        }()

        // Деградация техники (рост SWOLF в последней четверти относительно первой)
        let mainSwolfs = mainStyleLaps.compactMap(\.swolf)
        let swolfDrift: Double? = {
            guard mainSwolfs.count >= 8 else { return nil }
            let q = max(2, mainSwolfs.count / 4)
            let firstQ = mainSwolfs.prefix(q).reduce(0, +) / Double(q)
            let lastQ = mainSwolfs.suffix(q).reduce(0, +) / Double(q)
            guard firstQ > 0 else { return nil }
            return ((lastQ - firstQ) / firstQ) * 100.0
        }()

        let metrics = SwimMetrics(
            workoutID: workoutID,
            poolLengthMeters: poolLengthMeters,
            lapCount: enriched.count,
            activeSwimSec: activeSwimSec,
            totalRestSec: totalRestSec,
            avgPacePer100mSec: avgPace100,
            bestPacePer100mSec: bestPace100,
            avgSwolf: avgSwolf,
            avgStrokeRatePerMin: avgStrokeRate,
            avgStrokeCountPerLap: avgStrokeCount,
            paceStabilityCVPercent: paceCV,
            fatigueSwolfDriftPercent: swolfDrift,
            estimatedCSSPacePer100mSec: nil,
            dominantStrokeStyle: dominantStyle,
            calcVersion: AlgorithmVersion.swim
        )

        return (metrics, enriched)
    }
}
