import Foundation

public struct SkiAnalysisResult: Sendable {
    public let metrics: SkiMetrics
    public let segments: [WorkoutSegment]
    public let movingDistanceMeters: Double
    public let movingDurationSec: Double
    public let elevationGainMeters: Double
    public let elevationLossMeters: Double
}

public enum SkiEngine {
    public static func analyze(
        workoutID: UUID,
        gpsPoints rawPoints: [GPSPoint],
        hrPoints: [HRPoint],
        events: [WorkoutEvent] = [],
        config: SkiEngineConfig = .default
    ) -> SkiAnalysisResult? {
        let filtered = filterOutliers(rawPoints)
        guard filtered.count >= 2 else { return nil }

        let pauses = events.filter { $0.eventType == .pause }

        // Предвычисляем валидность каждого перехода i-1 -> i (разрыв на паузах и GPS-пропусках > maxGPSGapSec)
        let n = filtered.count
        var stepDist = Array(repeating: 0.0, count: n)
        var stepDt = Array(repeating: 0.0, count: n)
        var stepSpeed = Array(repeating: 0.0, count: n)
        var stepValidMove = Array(repeating: false, count: n)
        var cumulativeDist = Array(repeating: 0.0, count: n)

        var movingDist: Double = 0
        var movingSec: Double = 0

        for i in 1..<n {
            let t0 = filtered[i - 1].offsetSec
            let t1 = filtered[i].offsetSec
            let dt = t1 - t0
            let paused = overlapsPause(start: t0, end: t1, pauses: pauses)

            guard dt > 0, dt <= config.maxGPSGapSec, !paused else {
                cumulativeDist[i] = cumulativeDist[i - 1]
                continue
            }

            let d = haversineMeters(
                lat1: filtered[i - 1].latitude, lon1: filtered[i - 1].longitude,
                lat2: filtered[i].latitude, lon2: filtered[i].longitude
            )
            let calcSpeed = d / dt
            if calcSpeed > 28.0 {
                cumulativeDist[i] = cumulativeDist[i - 1]
                continue
            }

            let spd = (filtered[i].speedMps > 0 && filtered[i].speedMps < 25) ? filtered[i].speedMps : calcSpeed
            stepDt[i] = dt
            stepSpeed[i] = spd

            // Отсекаем GPS-дрейф на остановках: дистанция и время движения копятся только при реальном движении
            if spd >= config.movingSpeedThresholdMps {
                stepValidMove[i] = true
                stepDist[i] = d
                movingDist += d
                movingSec += dt
                cumulativeDist[i] = cumulativeDist[i - 1] + d
            } else {
                cumulativeDist[i] = cumulativeDist[i - 1]
            }
        }

        guard movingDist >= 50.0, movingSec >= 10.0 else { return nil }

        // Сглаживание высоты по дистанции (~35м) с учётом verticalAccuracy
        let smoothedAlt = smoothElevationByDistance(points: filtered, distances: cumulativeDist, windowMeters: 35.0)

        // Единый расчёт набора/потери высоты по гистерезису на валидных интервалах
        let (totalGain, totalLoss, stepGain, stepLoss) = computeElevationChanges(
            altitudes: smoothedAlt,
            validSteps: stepValidMove,
            hysteresis: config.elevationHysteresisMeters
        )

        let avgSpeed = movingDist / movingSec

        // 99-й перцентиль скорости на валидных движущихся шагах
        let movingSpeeds = (1..<n).compactMap { stepValidMove[$0] ? stepSpeed[$0] : nil }.sorted()
        let maxSpeed = movingSpeeds.isEmpty
            ? avgSpeed
            : movingSpeeds[min(movingSpeeds.count - 1, Int(Double(movingSpeeds.count) * 0.99))]

        // Уклон по дистанционному окну ~40 м
        let pointGrades = computePointGrades(distances: cumulativeDist, altitudes: smoothedAlt, windowMeters: 40.0)

        let segments = buildTerrainSegments(
            workoutID: workoutID,
            points: filtered,
            distances: cumulativeDist,
            altitudes: smoothedAlt,
            grades: pointGrades,
            stepDt: stepDt,
            stepDist: stepDist,
            stepValidMove: stepValidMove,
            stepGain: stepGain,
            stepLoss: stepLoss,
            hrPoints: hrPoints,
            pauses: pauses,
            config: config
        )

        // Grade-Adjusted Speed и SEI (исключаем крутые спуски < -5%, паузы и первые 5 мин разминки при длинной тренировке)
        let warmupCutoff = (movingSec > 1800) ? (filtered[0].offsetSec + 300.0) : filtered[0].offsetSec
        var adjSpeedWeightedSum: Double = 0
        var adjTimeSum: Double = 0
        var hrWeightedIntervals: [ClosedRange<Double>] = []

        for i in 1..<n {
            guard stepValidMove[i], filtered[i].offsetSec >= warmupCutoff, pointGrades[i] > -5.0 else { continue }
            let adj = gradeAdjustedSpeed(speedMps: stepSpeed[i], gradePercent: pointGrades[i], config: config)
            adjSpeedWeightedSum += adj * stepDt[i]
            adjTimeSum += stepDt[i]
            hrWeightedIntervals.append(filtered[i - 1].offsetSec...filtered[i].offsetSec)
        }
        let overallAdjSpeed = adjTimeSum > 0 ? (adjSpeedWeightedSum / adjTimeSum) : avgSpeed
        let overallAvgHR = timeWeightedAverageHR(in: warmupCutoff...(filtered.last?.offsetSec ?? 0), from: hrPoints, pauses: pauses)
        let overallSEI = overallAvgHR.flatMap { hr -> Double? in
            guard hr > 40 else { return nil }
            return (overallAdjSpeed * 60.0) / hr
        }

        let climbSpeed = weightedAvgSpeed(for: .climb, in: segments)
        let flatSpeed = weightedAvgSpeed(for: .flat, in: segments)
        let descentSpeed = weightedAvgSpeed(for: .descent, in: segments)

        let splits = buildInterpolatedKilometerSplits(
            points: filtered,
            distances: cumulativeDist,
            altitudes: smoothedAlt,
            stepDt: stepDt,
            stepValidMove: stepValidMove,
            stepGain: stepGain,
            hrPoints: hrPoints,
            pauses: pauses,
            config: config
        )

        let drift = computeCardiovascularDrift(
            points: filtered,
            stepDt: stepDt,
            stepSpeed: stepSpeed,
            stepValidMove: stepValidMove,
            grades: pointGrades,
            hrPoints: hrPoints,
            pauses: pauses,
            config: config
        )

        let stabilityCV = computeSpeedStabilityCV(splits: splits)
        let lateFade = computeLateFade(splits: splits)

        let metrics = SkiMetrics(
            workoutID: workoutID,
            avgSpeedMps: avgSpeed,
            maxSpeedMps: maxSpeed,
            gradeAdjustedSpeedMps: overallAdjSpeed,
            sei: overallSEI,
            climbAvgSpeedMps: climbSpeed,
            flatAvgSpeedMps: flatSpeed,
            descentAvgSpeedMps: descentSpeed,
            cardiovascularDriftPercent: drift,
            speedStabilityCVPercent: stabilityCV,
            lateFadePercent: lateFade,
            splits: splits,
            calcVersion: AlgorithmVersion.ski
        )

        return SkiAnalysisResult(
            metrics: metrics,
            segments: segments,
            movingDistanceMeters: movingDist,
            movingDurationSec: movingSec,
            elevationGainMeters: totalGain,
            elevationLossMeters: totalLoss
        )
    }

    public static func gradeAdjustedSpeed(
        speedMps: Double,
        gradePercent: Double,
        config: SkiEngineConfig = .default
    ) -> Double {
        let factor = 1.0 + config.kUp * max(0, gradePercent) - config.kDown * max(0, -gradePercent)
        return max(0, speedMps * max(0.5, factor))
    }

    /// Универсальные 1-км сплиты (для бега и вело) с линейной интерполяцией, темпом, пульсом и набором высоты.
    public static func buildKilometerSplits(
        gpsPoints rawPoints: [GPSPoint],
        hrPoints: [HRPoint],
        events: [WorkoutEvent] = []
    ) -> [SkiSplit] {
        guard let result = analyze(workoutID: UUID(), gpsPoints: rawPoints, hrPoints: hrPoints, events: events) else {
            return []
        }
        return result.metrics.splits
    }

    public static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0)
            * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    // MARK: - Helpers

    private static func overlapsPause(start: Double, end: Double, pauses: [WorkoutEvent]) -> Bool {
        for p in pauses {
            if p.endOffsetSec > start && p.startOffsetSec < end {
                return true
            }
        }
        return false
    }

    private static func filterOutliers(_ points: [GPSPoint]) -> [GPSPoint] {
        let sorted = points.sorted { $0.offsetSec < $1.offsetSec }
        var result: [GPSPoint] = []
        result.reserveCapacity(sorted.count)
        for p in sorted {
            guard p.horizontalAccuracy >= 0, p.horizontalAccuracy <= 30,
                  p.latitude >= -90, p.latitude <= 90,
                  p.longitude >= -180, p.longitude <= 180 else { continue }
            if let last = result.last {
                let dt = p.offsetSec - last.offsetSec
                if dt <= 0 { continue }
                let d = haversineMeters(lat1: last.latitude, lon1: last.longitude, lat2: p.latitude, lon2: p.longitude)
                if d / dt > 30.0 { continue }
            }
            result.append(p)
        }
        return result
    }

    private static func smoothElevationByDistance(
        points: [GPSPoint],
        distances: [Double],
        windowMeters: Double
    ) -> [Double] {
        let n = points.count
        // Отфильтровываем точки с невалидной вертикальной точностью (заменяем начальные и промежуточные выбросы)
        var raw = points.map(\.altitudeMeters)
        let firstValidAlt = points.first(where: { $0.verticalAccuracy >= 0 && $0.verticalAccuracy <= 25 })?.altitudeMeters
        var lastValidAlt: Double? = firstValidAlt
        for i in 0..<n {
            if points[i].verticalAccuracy >= 0 && points[i].verticalAccuracy <= 25 {
                lastValidAlt = points[i].altitudeMeters
            } else if let valid = lastValidAlt {
                raw[i] = valid
            }
        }

        let halfWin = windowMeters / 2.0
        var smoothed = raw
        var left = 0
        var right = 0

        for i in 0..<n {
            while left < i && distances[i] - distances[left] > halfWin { left += 1 }
            while right < n - 1 && distances[right] - distances[i] < halfWin { right += 1 }
            var sum = 0.0
            var count = 0
            for j in left...right {
                sum += raw[j]
                count += 1
            }
            if count > 0 {
                smoothed[i] = sum / Double(count)
            }
        }
        return smoothed
    }

    private static func computeElevationChanges(
        altitudes: [Double],
        validSteps: [Bool],
        hysteresis: Double
    ) -> (gain: Double, loss: Double, stepGain: [Double], stepLoss: [Double]) {
        let n = altitudes.count
        var gain = 0.0
        var loss = 0.0
        var stepGain = Array(repeating: 0.0, count: n)
        var stepLoss = Array(repeating: 0.0, count: n)
        guard n >= 2 else { return (0, 0, stepGain, stepLoss) }

        var refAlt = altitudes[0]
        for i in 1..<n {
            if !validSteps[i] {
                refAlt = altitudes[i]
                continue
            }
            let diff = altitudes[i] - refAlt
            if diff >= hysteresis {
                gain += diff
                stepGain[i] = diff
                refAlt = altitudes[i]
            } else if diff <= -hysteresis {
                loss += abs(diff)
                stepLoss[i] = abs(diff)
                refAlt = altitudes[i]
            }
        }
        return (gain, loss, stepGain, stepLoss)
    }

    private static func computePointGrades(distances: [Double], altitudes: [Double], windowMeters: Double) -> [Double] {
        let n = distances.count
        var grades = Array(repeating: 0.0, count: n)
        var left = 0
        var right = 0
        let halfWin = windowMeters / 2.0

        for i in 0..<n {
            while left < i && distances[i] - distances[left] > halfWin { left += 1 }
            while right < n - 1 && distances[right] - distances[i] < halfWin { right += 1 }
            let dd = distances[right] - distances[left]
            if dd >= 15.0 {
                let dh = altitudes[right] - altitudes[left]
                grades[i] = max(-25.0, min(25.0, (dh / dd) * 100.0))
            }
        }
        return grades
    }

    private static func classifyTerrain(_ grade: Double, config: SkiEngineConfig) -> TerrainType {
        if grade >= config.climbGradeThreshold { return .climb }
        if grade <= config.descentGradeThreshold { return .descent }
        return .flat
    }

    private static func buildTerrainSegments(
        workoutID: UUID,
        points: [GPSPoint],
        distances: [Double],
        altitudes: [Double],
        grades: [Double],
        stepDt: [Double],
        stepDist: [Double],
        stepValidMove: [Bool],
        stepGain: [Double],
        stepLoss: [Double],
        hrPoints: [HRPoint],
        pauses: [WorkoutEvent],
        config: SkiEngineConfig
    ) -> [WorkoutSegment] {
        struct RawSpan {
            var terrain: TerrainType
            var startIdx: Int
            var endIdx: Int
        }

        var spans: [RawSpan] = []
        for i in 0..<points.count {
            let t = classifyTerrain(grades[i], config: config)
            if let last = spans.last, last.terrain == t {
                spans[spans.count - 1].endIdx = i
            } else {
                spans.append(RawSpan(terrain: t, startIdx: i, endIdx: i))
            }
        }

        var merged: [RawSpan] = []
        for span in spans {
            let dist = distances[span.endIdx] - distances[span.startIdx]
            if dist < config.minSegmentDistanceMeters, !merged.isEmpty {
                merged[merged.count - 1].endIdx = span.endIdx
            } else if let last = merged.last, last.terrain == span.terrain {
                merged[merged.count - 1].endIdx = span.endIdx
            } else {
                merged.append(span)
            }
        }

        var result: [WorkoutSegment] = []
        for (idx, span) in merged.enumerated() {
            var segDist = 0.0
            var segMovingDur = 0.0
            var segGain = 0.0
            var segLoss = 0.0
            if span.endIdx > span.startIdx {
                for j in (span.startIdx + 1)...span.endIdx where stepValidMove[j] {
                    segDist += stepDist[j]
                    segMovingDur += stepDt[j]
                    segGain += stepGain[j]
                    segLoss += stepLoss[j]
                }
            }
            guard segDist >= 20.0, segMovingDur >= 5.0 else { continue }

            let startT = points[span.startIdx].offsetSec
            let endT = points[span.endIdx].offsetSec
            let netDh = altitudes[span.endIdx] - altitudes[span.startIdx]
            let avgGrade = (netDh / segDist) * 100.0
            let avgSpeed = segDist / segMovingDur
            let avgHR = timeWeightedAverageHR(in: startT...endT, from: hrPoints, pauses: pauses)
            let sei: Double? = (avgGrade > -5.0 && avgHR != nil && (avgHR ?? 0) > 40)
                ? (gradeAdjustedSpeed(speedMps: avgSpeed, gradePercent: avgGrade, config: config) * 60.0) / avgHR!
                : nil

            result.append(WorkoutSegment(
                workoutID: workoutID,
                seqIndex: idx,
                terrainType: span.terrain,
                startOffsetSec: startT,
                endOffsetSec: endT,
                distanceMeters: segDist,
                durationSec: segMovingDur,
                elevationGainMeters: segGain,
                elevationLossMeters: segLoss,
                avgGradePercent: avgGrade,
                avgSpeedMps: avgSpeed,
                avgHeartRate: avgHR,
                sei: sei
            ))
        }
        return result
    }

    /// Линейно интерполированные километровые сплиты (ровно по 1000м), с разделением moving и elapsed времени.
    private static func buildInterpolatedKilometerSplits(
        points: [GPSPoint],
        distances: [Double],
        altitudes: [Double],
        stepDt: [Double],
        stepValidMove: [Bool],
        stepGain: [Double],
        hrPoints: [HRPoint],
        pauses: [WorkoutEvent],
        config: SkiEngineConfig
    ) -> [SkiSplit] {
        var splits: [SkiSplit] = []
        var kmIndex = 1
        var nextThreshold = 1000.0

        var splitStartTime = points[0].offsetSec
        var splitStartAlt = altitudes[0]
        var splitStartDist = 0.0
        var splitMovingDur = 0.0
        var splitGain = 0.0

        for i in 1..<points.count {
            let dPrev = distances[i - 1]
            let dCurr = distances[i]
            let stepD = dCurr - dPrev
            let dtStep = stepValidMove[i] ? stepDt[i] : 0.0
            let gStep = stepGain[i]

            var remainingMoveDt = dtStep
            var remainingGain = gStep
            var cursorD = dPrev
            var cursorT = points[i - 1].offsetSec
            var cursorAlt = altitudes[i - 1]

            while stepD > 0 && dCurr >= nextThreshold {
                let frac = (nextThreshold - cursorD) / (dCurr - cursorD)
                let crossT = cursorT + (points[i].offsetSec - cursorT) * frac
                let crossAlt = cursorAlt + (altitudes[i] - cursorAlt) * frac
                let partMoveDt = remainingMoveDt * frac
                let partGain = remainingGain * frac

                splitMovingDur += partMoveDt
                splitGain += partGain

                let dist = nextThreshold - splitStartDist
                let elapsed = max(1.0, crossT - splitStartTime)
                let moveDur = max(1.0, splitMovingDur)
                let avgSpeed = dist / moveDur
                let avgGrade = ((crossAlt - splitStartAlt) / dist) * 100.0
                let avgHR = timeWeightedAverageHR(in: splitStartTime...crossT, from: hrPoints, pauses: pauses)
                let sei = avgHR.flatMap { hr -> Double? in
                    guard hr > 40 else { return nil }
                    return (gradeAdjustedSpeed(speedMps: avgSpeed, gradePercent: avgGrade, config: config) * 60.0) / hr
                }

                splits.append(SkiSplit(
                    kilometerIndex: kmIndex,
                    distanceMeters: dist,
                    durationSec: elapsed,
                    movingDurationSec: moveDur,
                    avgSpeedMps: avgSpeed,
                    avgHeartRate: avgHR,
                    elevationGainMeters: splitGain,
                    sei: sei
                ))

                kmIndex += 1
                splitStartDist = nextThreshold
                splitStartTime = crossT
                splitStartAlt = crossAlt
                nextThreshold += 1000.0

                remainingMoveDt -= partMoveDt
                remainingGain -= partGain
                cursorD = splitStartDist
                cursorT = crossT
                cursorAlt = crossAlt
                splitMovingDur = 0
                splitGain = 0
            }

            splitMovingDur += remainingMoveDt
            splitGain += remainingGain
        }

        // Последний неполный отрезок (если ≥ 150 м)
        let finalDist = (distances.last ?? 0) - splitStartDist
        if finalDist >= 150.0, splitMovingDur >= 10.0, let lastPoint = points.last, let lastAlt = altitudes.last {
            let elapsed = max(1.0, lastPoint.offsetSec - splitStartTime)
            let avgSpeed = finalDist / splitMovingDur
            let avgGrade = ((lastAlt - splitStartAlt) / finalDist) * 100.0
            let avgHR = timeWeightedAverageHR(in: splitStartTime...lastPoint.offsetSec, from: hrPoints, pauses: pauses)
            let sei = avgHR.flatMap { hr -> Double? in
                guard hr > 40 else { return nil }
                return (gradeAdjustedSpeed(speedMps: avgSpeed, gradePercent: avgGrade, config: config) * 60.0) / hr
            }
            splits.append(SkiSplit(
                kilometerIndex: kmIndex,
                distanceMeters: finalDist,
                durationSec: elapsed,
                movingDurationSec: splitMovingDur,
                avgSpeedMps: avgSpeed,
                avgHeartRate: avgHR,
                elevationGainMeters: splitGain,
                sei: sei
            ))
        }

        return splits
    }

    private static func computeCardiovascularDrift(
        points: [GPSPoint],
        stepDt: [Double],
        stepSpeed: [Double],
        stepValidMove: [Bool],
        grades: [Double],
        hrPoints: [HRPoint],
        pauses: [WorkoutEvent],
        config: SkiEngineConfig
    ) -> Double? {
        guard let firstT = points.first?.offsetSec, let lastT = points.last?.offsetSec else { return nil }
        let total = lastT - firstT
        guard total >= 1800, hrPoints.count >= 20 else { return nil }

        let warmupEnd = total >= 2700 ? firstT + 600 : firstT + total * 0.15
        let midT = warmupEnd + (lastT - warmupEnd) / 2.0

        func halfStats(from startT: Double, to endT: Double) -> (sei: Double, meanGrade: Double)? {
            var adjSum = 0.0
            var gradeSum = 0.0
            var dtSum = 0.0
            for i in 1..<points.count {
                let t = points[i].offsetSec
                guard t >= startT, t <= endT, stepValidMove[i], grades[i] > -5.0 else { continue }
                let dt = stepDt[i]
                adjSum += gradeAdjustedSpeed(speedMps: stepSpeed[i], gradePercent: grades[i], config: config) * dt
                gradeSum += grades[i] * dt
                dtSum += dt
            }
            guard dtSum > 180, let hr = timeWeightedAverageHR(in: startT...endT, from: hrPoints, pauses: pauses), hr > 40 else {
                return nil
            }
            return (((adjSum / dtSum) * 60.0) / hr, gradeSum / dtSum)
        }

        guard let h1 = halfStats(from: warmupEnd, to: midT),
              let h2 = halfStats(from: midT, to: lastT),
              h1.sei > 0 else { return nil }

        // Если средний рельеф половин слишком разный (> 2% разница уклона), дрейф недостоверен
        if abs(h1.meanGrade - h2.meanGrade) > 2.0 {
            return nil
        }

        return ((h1.sei - h2.sei) / h1.sei) * 100.0
    }

    private static func computeSpeedStabilityCV(splits: [SkiSplit]) -> Double? {
        let fullSplits = splits.filter { $0.distanceMeters >= 950 }
        guard fullSplits.count >= 3 else { return nil }
        let values = fullSplits.map(\.avgSpeedMps)
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return nil }
        let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count)
        return (sqrt(variance) / mean) * 100.0
    }

    private static func computeLateFade(splits: [SkiSplit]) -> Double? {
        let fullSplits = splits.filter { $0.distanceMeters >= 950 }
        guard fullSplits.count >= 4 else { return nil }
        let quarter = max(1, fullSplits.count / 4)
        let firstAvg = fullSplits.prefix(quarter).map(\.avgSpeedMps).reduce(0, +) / Double(quarter)
        let lastAvg = fullSplits.suffix(quarter).map(\.avgSpeedMps).reduce(0, +) / Double(quarter)
        guard firstAvg > 0 else { return nil }
        return ((firstAvg - lastAvg) / firstAvg) * 100.0
    }

    private static func weightedAvgSpeed(for terrain: TerrainType, in segments: [WorkoutSegment]) -> Double? {
        let matching = segments.filter { $0.terrainType == terrain }
        let dist = matching.reduce(0.0) { $0 + $1.distanceMeters }
        let dur = matching.reduce(0.0) { $0 + $1.durationSec }
        guard dur > 0 else { return nil }
        return dist / dur
    }

    /// Взвешенное по времени среднее ЧСС (устойчиво к нерегулярным интервалам замеров и паузам).
    public static func timeWeightedAverageHR(
        in range: ClosedRange<Double>,
        from hrPoints: [HRPoint],
        pauses: [WorkoutEvent] = []
    ) -> Double? {
        let pts = hrPoints
            .filter { range.contains($0.offsetSec) && $0.bpm > 30 && $0.bpm < 240 }
            .sorted { $0.offsetSec < $1.offsetSec }
        guard !pts.isEmpty else { return nil }
        if pts.count == 1 { return pts[0].bpm }

        var weightedSum = 0.0
        var totalTime = 0.0
        for i in 1..<pts.count {
            let t0 = pts[i - 1].offsetSec
            let t1 = pts[i].offsetSec
            let dt = t1 - t0
            guard dt > 0, dt <= 60.0, !overlapsPause(start: t0, end: t1, pauses: pauses) else { continue }
            let midHR = (pts[i - 1].bpm + pts[i].bpm) / 2.0
            weightedSum += midHR * dt
            totalTime += dt
        }
        guard totalTime > 0 else {
            return pts.reduce(0.0) { $0 + $1.bpm } / Double(pts.count)
        }
        return weightedSum / totalTime
    }
}
