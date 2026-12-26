import Foundation

public struct RecoveryDrivers: Codable, Equatable, Sendable {
    public var hrvZScore: Double?
    public var rhrZScore: Double?
    public var sleepZScore: Double?
    public var tsbValue: Double?

    public init(hrvZScore: Double? = nil, rhrZScore: Double? = nil, sleepZScore: Double? = nil, tsbValue: Double? = nil) {
        self.hrvZScore = hrvZScore
        self.rhrZScore = rhrZScore
        self.sleepZScore = sleepZScore
        self.tsbValue = tsbValue
    }
}

public enum PerformanceEngine {
    /// Расчёт TRIMP по модели Банистера (муж: 0.64 * e^(1.92*HRR), жен: 0.86 * e^(1.67*HRR)).
    /// Учитывает паузы; если нет ни HR, ни RPE – возвращает nil (не выдумывает фиктивную нагрузку).
    public static func calculateTRIMP(
        hrPoints: [HRPoint],
        durationSec: Double,
        avgHeartRate: Double?,
        rpe: Int?,
        events: [WorkoutEvent] = [],
        profile: AthleteProfile
    ) -> Double? {
        let (a, k): (Double, Double) = {
            switch profile.biologicalSex {
            case .female: return (0.86, 1.67)
            case .male: return (0.64, 1.92)
            case .other: return (0.75, 1.80)
            }
        }()
        let hrReserve = max(20.0, profile.maxHeartRate - profile.restingHeartRate)
        let pauses = events.filter { $0.eventType == .pause }
        let pauseSec = pauses.reduce(0.0) { $0 + max(0, $1.endOffsetSec - $1.startOffsetSec) }
        let activeDurSec = max(0, durationSec - pauseSec)

        let sorted = hrPoints.filter { $0.bpm > 30 && $0.bpm < 240 }.sorted { $0.offsetSec < $1.offsetSec }
        if sorted.count >= 2 {
            var trimp = 0.0
            var coveredSec = 0.0
            for i in 1..<sorted.count {
                let t0 = sorted[i - 1].offsetSec
                let t1 = sorted[i].offsetSec
                let dtSec = t1 - t0
                guard dtSec > 0, dtSec <= 120.0 else { continue }
                if pauses.contains(where: { $0.endOffsetSec > t0 && $0.startOffsetSec < t1 }) { continue }

                let dtMin = dtSec / 60.0
                let bpm = (sorted[i].bpm + sorted[i - 1].bpm) / 2.0
                let hrr = max(0, min(1.05, (bpm - profile.restingHeartRate) / hrReserve))
                trimp += dtMin * hrr * a * exp(k * hrr)
                coveredSec += dtSec
            }
            let minCoverageSec = activeDurSec > 0 ? max(30.0, activeDurSec * 0.5) : 30.0
            if coveredSec >= minCoverageSec {
                return trimp
            }
        }

        if let avgHR = avgHeartRate, avgHR > profile.restingHeartRate, activeDurSec > 0 {
            let activeDurMin = activeDurSec / 60.0
            let hrr = max(0, min(1.05, (avgHR - profile.restingHeartRate) / hrReserve))
            return activeDurMin * hrr * a * exp(k * hrr)
        }

        // Явный sRPE fallback только если пользователь сам ввёл RPE
        if let rpe, rpe >= 1, rpe <= 10, durationSec > 0 {
            return (durationSec / 60.0) * Double(rpe) * 0.15
        }

        return nil
    }

    /// Расчёт границ 5 пульсовых зон по методу Карвонена (% от резерва пульса HRR = HRmax − HRrest).
    /// Возвращает 4 пороговых значения в уд/мин: [граница Z1/Z2, Z2/Z3, Z3/Z4, Z4/Z5].
    public static func heartRateZoneBounds(maxHeartRate: Double, restingHeartRate: Double) -> [Int] {
        let reserve = max(20.0, maxHeartRate - restingHeartRate)
        return [0.60, 0.70, 0.80, 0.90].map { pct in
            Int((restingHeartRate + reserve * pct).rounded())
        }
    }

    /// Распределение времени по 5 пульсовым зонам по резерву пульса (метод Карвонена), без пауз.
    public static func calculateHeartRateZones(
        hrPoints: [HRPoint],
        maxHeartRate: Double,
        restingHeartRate: Double = 59,
        events: [WorkoutEvent] = []
    ) -> HeartRateZoneSummary {
        guard maxHeartRate > restingHeartRate + 20 else { return HeartRateZoneSummary() }
        let sorted = hrPoints.filter { $0.bpm > 30 && $0.bpm < 240 }.sorted { $0.offsetSec < $1.offsetSec }
        guard sorted.count >= 2 else { return HeartRateZoneSummary() }
        let pauses = events.filter { $0.eventType == .pause }
        let reserve = maxHeartRate - restingHeartRate
        var summary = HeartRateZoneSummary()

        for i in 1..<sorted.count {
            let t0 = sorted[i - 1].offsetSec
            let t1 = sorted[i].offsetSec
            let dt = t1 - t0
            guard dt > 0, dt <= 60.0 else { continue }
            if pauses.contains(where: { $0.endOffsetSec > t0 && $0.startOffsetSec < t1 }) { continue }

            let midBpm = (sorted[i - 1].bpm + sorted[i].bpm) / 2.0
            let hrr = (midBpm - restingHeartRate) / reserve
            switch hrr {
            case ..<0.60: summary.zone1Sec += dt
            case 0.60..<0.70: summary.zone2Sec += dt
            case 0.70..<0.80: summary.zone3Sec += dt
            case 0.80..<0.90: summary.zone4Sec += dt
            default: summary.zone5Sec += dt
            }
        }
        return summary
    }

    /// Расчёт дневных ATL (7 дн), CTL (42 дн), TSB (= prevCTL - prevATL, предтренировочная свежесть дня),
    /// Recovery Score и Training Readiness непрерывно до сегодняшнего дня (через дни отдыха).
    public static func computeDailyPerformanceSeries(
        workouts: [Workout],
        biometrics: [DailyBiometrics],
        through endDay: Date? = nil,
        calendar: Calendar = .current
    ) -> [DailyPerformance] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone

        var trimpByDay: [String: Double] = [:]
        for w in workouts where !w.isDeleted && w.effectiveIncludeInTrainingLoad {
            let key = formatter.string(from: w.startDate)
            trimpByDay[key, default: 0] += (w.trimp ?? 0)
        }

        let bioByDay = Dictionary(uniqueKeysWithValues: biometrics.map { ($0.dateKey, $0) })
        let allKeys = Set(trimpByDay.keys).union(bioByDay.keys)
        guard let minKey = allKeys.min(), let maxKey = allKeys.max(),
              let startDate = formatter.date(from: minKey),
              let maxDataDate = formatter.date(from: maxKey) else {
            return []
        }

        let targetEndDate: Date
        if let endDay {
            targetEndDate = max(maxDataDate, calendar.startOfDay(for: endDay))
        } else {
            targetEndDate = maxDataDate
        }

        var dates: [String] = []
        var cursor = startDate
        while cursor <= targetEndDate {
            dates.append(formatter.string(from: cursor))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        var atl = 0.0
        var ctl = 0.0
        var result: [DailyPerformance] = []
        result.reserveCapacity(dates.count)

        var hrvWindow: [Double] = []
        var rhrWindow: [Double] = []
        var sleepWindow: [Double] = []

        for key in dates {
            let prevATL = atl
            let prevCTL = ctl
            // Предтренировочная свежесть утра этого дня (TSB = CTL_вчера - ATL_вчера)
            let tsb = prevCTL - prevATL
            let dailyLoad = trimpByDay[key] ?? 0

            atl = prevATL + (dailyLoad - prevATL) / 7.0
            ctl = prevCTL + (dailyLoad - prevCTL) / 42.0

            let bio = bioByDay[key]
            var drivers = RecoveryDrivers(tsbValue: tsb)
            var weightedSum = 0.0
            var weightTotal = 0.0

            if let hrv = bio?.effectiveHRVMs {
                let z = zScore(value: hrv, history: hrvWindow)
                drivers.hrvZScore = z
                if let z {
                    weightedSum += clampZ(z) * 0.35
                    weightTotal += 0.35
                }
                hrvWindow.append(hrv)
                if hrvWindow.count > 30 { hrvWindow.removeFirst() }
            }

            if let rhr = bio?.restingHeartRateBpm {
                let z = zScore(value: rhr, history: rhrWindow).map { -$0 }
                drivers.rhrZScore = z
                if let z {
                    weightedSum += clampZ(z) * 0.25
                    weightTotal += 0.25
                }
                rhrWindow.append(rhr)
                if rhrWindow.count > 30 { rhrWindow.removeFirst() }
            }

            if let sleep = bio?.sleepTotalMinutes {
                let z = zScore(value: sleep, history: sleepWindow)
                drivers.sleepZScore = z
                if let z {
                    weightedSum += clampZ(z) * 0.25
                    weightTotal += 0.25
                }
                sleepWindow.append(sleep)
                if sleepWindow.count > 30 { sleepWindow.removeFirst() }
            }

            let tsbNorm = max(-2.0, min(2.0, tsb / 15.0))
            weightedSum += tsbNorm * 0.15
            weightTotal += 0.15

            // Показываем Recovery Score только при наличии достаточного покрытия биометрии (>= 0.50 веса)
            let recoveryScore: Double? = weightTotal >= 0.50
                ? max(5, min(100, 65.0 + (weightedSum / weightTotal) * 20.0))
                : nil

            let readinessScore: Double? = recoveryScore.map { rec in
                max(5, min(100, rec * 0.8 + max(0, min(100, 60.0 + tsb * 1.5)) * 0.2))
            }

            let driversJSON = (try? JSONEncoder().encode(drivers)).flatMap { String(data: $0, encoding: .utf8) }

            result.append(DailyPerformance(
                dateKey: key,
                dailyTrimp: dailyLoad,
                atl: atl,
                ctl: ctl,
                tsb: tsb,
                recoveryScore: recoveryScore,
                readinessScore: readinessScore,
                recoveryDriversJSON: driversJSON,
                calcVersion: AlgorithmVersion.performance
            ))
        }

        return result
    }

    private static func zScore(value: Double, history: [Double]) -> Double? {
        guard history.count >= 7 else { return nil }
        let mean = history.reduce(0, +) / Double(history.count)
        let variance = history.reduce(0) { $0 + pow($1 - mean, 2) } / Double(history.count)
        let std = sqrt(variance)
        guard std > 0.001 else { return 0 }
        return (value - mean) / std
    }

    private static func clampZ(_ z: Double) -> Double {
        max(-2.5, min(2.5, z))
    }
}
