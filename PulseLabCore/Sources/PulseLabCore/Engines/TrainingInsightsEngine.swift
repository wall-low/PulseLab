import Foundation

// MARK: - Weekly HR Zone Distribution & 80/20 Polarized Balance

public struct WeeklyZoneDistribution: Sendable, Equatable {
    public let days: Int
    public let zoneSeconds: [Double] // 5 elements: Z1..Z5
    public let totalSeconds: Double
    public let workoutCount: Int
    public let hrTrackedWorkouts: Int
    public let easyPercent: Double     // Z1 + Z2
    public let moderatePercent: Double // Z3
    public let hardPercent: Double     // Z4 + Z5
    public let statusTitle: String
    public let advice: String

    public var hasData: Bool { totalSeconds >= 60 }
    public var hrCoveragePercent: Double {
        guard workoutCount > 0 else { return 0 }
        return (Double(hrTrackedWorkouts) / Double(workoutCount)) * 100.0
    }

    public static func empty(days: Int) -> WeeklyZoneDistribution {
        WeeklyZoneDistribution(
            days: days, zoneSeconds: [0, 0, 0, 0, 0], totalSeconds: 0, workoutCount: 0, hrTrackedWorkouts: 0,
            easyPercent: 0, moderatePercent: 0, hardPercent: 0, statusTitle: "Нет данных", advice: ""
        )
    }
}

// MARK: - Perceived Load (RPE vs TRIMP)

public enum PerceivedLoadStatus: String, Sendable {
    case fresh
    case balanced
    case elevatedFatigue
    case insufficientData
}

public struct PerceivedLoadPoint: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let sportType: SportType
    public let trimp: Double
    public let rpe: Int
    public let sessionRPE: Double // durationMin * rpe
}

public struct PerceivedLoadInsight: Sendable, Equatable {
    public let workoutCount: Int
    public let avgRPE: Double?
    public let recentRpePer100Trimp: Double?
    public let baselineRpePer100Trimp: Double?
    public let deltaPercent: Double?
    public let status: PerceivedLoadStatus
    public let headline: String
    public let detail: String
    public let recentPoints: [PerceivedLoadPoint]

    public static let empty = PerceivedLoadInsight(
        workoutCount: 0, avgRPE: nil, recentRpePer100Trimp: nil, baselineRpePer100Trimp: nil,
        deltaPercent: nil, status: .insufficientData, headline: "Нет данных", detail: "", recentPoints: []
    )
}

// MARK: - Daily Actionable Training Recommendation

public enum DriverTone: String, Sendable {
    case good
    case neutral
    case warn
}

public struct ReadinessDriverChip: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let value: String
    public let tone: DriverTone
}

public enum RecommendationLevel: String, Sendable {
    case rest
    case easy
    case moderate
    case push
}

public struct DailyTrainingRecommendation: Sendable, Equatable {
    public let level: RecommendationLevel
    public let headline: String
    public let suggestedSession: String
    public let targetHRBand: String
    public let drivers: [ReadinessDriverChip]
    public let note: String

    public static let empty = DailyTrainingRecommendation(
        level: .moderate, headline: "Загрузка...", suggestedSession: "", targetHRBand: "", drivers: [], note: ""
    )
}

// MARK: - Running Analytics

public struct RunningWeeklyVolume: Identifiable, Sendable, Equatable {
    public let id: String
    public let weekStart: Date
    public let label: String
    public let distanceKm: Double
    public let durationMin: Double
    public let runCount: Int
}

public struct RunningTrendPoint: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let distanceKm: Double
    public let paceSecPerKm: Double
    public let avgHeartRate: Double?
    public let rpe: Int?
    public let efficiencyIndex: Double? // m / beat (speedMps * 60 / avgHR)
    public let hasGPS: Bool
}

public struct RunningRecord: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let value: String
    public let subtitle: String
    public let workoutID: UUID
}

public struct RunningAnalyticsSummary: Sendable, Equatable {
    public let totalRuns: Int
    public let last30DaysKm: Double
    public let last30DaysRuns: Int
    public let avgPaceSecPerKm30d: Double?
    public let avgHeartRate30d: Double?
    public let avgRPE30d: Double?
    public let avgEfficiency30d: Double?
    public let weeklyVolumes: [RunningWeeklyVolume]
    public let trendPoints: [RunningTrendPoint]
    public let records: [RunningRecord]

    public static let empty = RunningAnalyticsSummary(
        totalRuns: 0, last30DaysKm: 0, last30DaysRuns: 0, avgPaceSecPerKm30d: nil,
        avgHeartRate30d: nil, avgRPE30d: nil, avgEfficiency30d: nil,
        weeklyVolumes: [], trendPoints: [], records: []
    )
}

// MARK: - Engine

public enum TrainingInsightsEngine {

    /// Недельная (или N-дневная) пирамида пульсовых зон Карвонена и оценка баланса 80/20.
    public static func computeZoneDistribution(
        workouts: [Workout],
        tracksByWorkoutID: [UUID: WorkoutTrack],
        profile: AthleteProfile,
        days: Int = 7,
        referenceDate: Date = Date()
    ) -> WeeklyZoneDistribution {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: referenceDate) ?? .distantPast
        let relevant = workouts.filter {
            !$0.isDeleted && $0.effectiveIncludeInTrainingLoad && $0.startDate >= cutoff
        }

        var z = [0.0, 0.0, 0.0, 0.0, 0.0]
        var trackedCount = 0
        let reserve = max(20.0, profile.maxHeartRate - profile.restingHeartRate)

        for w in relevant {
            if let track = tracksByWorkoutID[w.id], track.hrPoints.count >= 2 {
                let s = PerformanceEngine.calculateHeartRateZones(
                    hrPoints: track.hrPoints,
                    maxHeartRate: profile.maxHeartRate,
                    restingHeartRate: profile.restingHeartRate
                )
                if s.totalSec >= 30 {
                    z[0] += s.zone1Sec
                    z[1] += s.zone2Sec
                    z[2] += s.zone3Sec
                    z[3] += s.zone4Sec
                    z[4] += s.zone5Sec
                    trackedCount += 1
                    continue
                }
            }
            // Fallback по среднему пульсу тренировки, если детальный HR-трек не загружен
            if let avgHR = w.avgHeartRate, avgHR > 40, w.durationSec >= 60 {
                let hrr = (avgHR - profile.restingHeartRate) / reserve
                let idx: Int
                switch hrr {
                case ..<0.60: idx = 0
                case 0.60..<0.70: idx = 1
                case 0.70..<0.80: idx = 2
                case 0.80..<0.90: idx = 3
                default: idx = 4
                }
                z[idx] += w.durationSec
                trackedCount += 1
            }
        }

        let total = z.reduce(0, +)
        guard total >= 60 else {
            return WeeklyZoneDistribution(
                days: days,
                zoneSeconds: z,
                totalSeconds: 0,
                workoutCount: relevant.count,
                hrTrackedWorkouts: trackedCount,
                easyPercent: 0,
                moderatePercent: 0,
                hardPercent: 0,
                statusTitle: "Нет данных по пульсу",
                advice: "Добавь тренировки с пульсом за последние \(days) дн., чтобы увидеть распределение по зонам."
            )
        }

        let easyPct = ((z[0] + z[1]) / total) * 100.0
        let modPct = (z[2] / total) * 100.0
        let hardPct = ((z[3] + z[4]) / total) * 100.0

        let statusTitle: String
        let advice: String
        if hardPct >= 35 {
            statusTitle = "Перекос в тяжёлые зоны (Z4–Z5)"
            advice = "Доля тяжёлой работы \(Int(hardPct.rounded()))% – для роста базы и быстрого восстановления добавь спокойные сессии в Z2."
        } else if easyPct >= 65 && hardPct <= 30 {
            statusTitle = "Хороший баланс 80/20"
            advice = "Лёгкая база \(Int(easyPct.rounded()))%, интенсивная работа \(Int(hardPct.rounded()))% – оптимальное соотношение для прогресса."
        } else if modPct >= 35 {
            statusTitle = "Много средней зоны (Z3)"
            advice = "Попробуй разделить тренировки: делать лёгкие ещё спокойнее (Z2), а тяжёлые – короче и качественнее."
        } else {
            statusTitle = "Спокойная базовая неделя"
            advice = "Хорошая аэробная база (\(Int(easyPct.rounded()))% в Z1–Z2). При хорошем восстановлении можно добавить 1 темповую работу."
        }

        return WeeklyZoneDistribution(
            days: days,
            zoneSeconds: z,
            totalSeconds: total,
            workoutCount: relevant.count,
            hrTrackedWorkouts: trackedCount,
            easyPercent: easyPct,
            moderatePercent: modPct,
            hardPercent: hardPct,
            statusTitle: statusTitle,
            advice: advice
        )
    }

    /// Сравнение субъективной тяжести (RPE 1–10 с Apple Watch) и объективной пульсовой нагрузки (TRIMP).
    public static func computePerceivedLoadInsight(
        workouts: [Workout],
        referenceDate: Date = Date()
    ) -> PerceivedLoadInsight {
        let cutoff60 = Calendar.current.date(byAdding: .day, value: -60, to: referenceDate) ?? .distantPast
        let cutoff14 = Calendar.current.date(byAdding: .day, value: -14, to: referenceDate) ?? .distantPast

        let points: [PerceivedLoadPoint] = workouts
            .filter { !$0.isDeleted && $0.effectiveIncludeInTrainingLoad && $0.startDate >= cutoff60 }
            .compactMap { w in
                guard let rpe = w.rpe, rpe >= 1, rpe <= 10, let trimp = w.trimp, trimp >= 8 else { return nil }
                return PerceivedLoadPoint(
                    id: w.id,
                    date: w.startDate,
                    sportType: w.sportType,
                    trimp: trimp,
                    rpe: rpe,
                    sessionRPE: (w.durationSec / 60.0) * Double(rpe)
                )
            }
            .sorted { $0.date < $1.date }

        guard !points.isEmpty else {
            return PerceivedLoadInsight(
                workoutCount: 0,
                avgRPE: nil,
                recentRpePer100Trimp: nil,
                baselineRpePer100Trimp: nil,
                deltaPercent: nil,
                status: .insufficientData,
                headline: "Пока нет оценок тяжести",
                detail: "Отмечай тяжесть (1–10) на Apple Watch после тренировок, чтобы отслеживать скрытую усталость.",
                recentPoints: []
            )
        }

        let avgRPE = Double(points.map(\.rpe).reduce(0, +)) / Double(points.count)
        let recent = points.filter { $0.date >= cutoff14 }
        let baseline = points.filter { $0.date < cutoff14 }

        func rpeRatio(_ arr: [PerceivedLoadPoint]) -> Double? {
            guard arr.count >= 2 else { return nil }
            let sumSessionRPE = arr.map(\.sessionRPE).reduce(0, +)
            let sumTrimp = arr.map(\.trimp).reduce(0, +)
            guard sumTrimp > 10 else { return nil }
            return (sumSessionRPE / sumTrimp) * 10.0
        }

        let recentRatio = rpeRatio(recent)
        let baseRatio = rpeRatio(baseline) ?? rpeRatio(points)

        var deltaPct: Double? = nil
        var status: PerceivedLoadStatus = .balanced
        var headline = "Нормальное соответствие пульса и ощущений"
        var detail = String(format: "Средняя тяжесть %.1f / 10 по %d тренировкам – организм переносит нагрузку ровно.", avgRPE, points.count)

        if let r = recentRatio, let b = baseRatio, b > 0, baseline.count >= 3 {
            let delta = ((r - b) / b) * 100.0
            deltaPct = delta
            if delta >= 15 {
                status = .elevatedFatigue
                headline = "Ощущается тяжелее обычного (+\(Int(delta.rounded()))%)"
                detail = "При привычном пульсе субъективная тяжесть (RPE) выросла – возможна накопленная усталость, стоит добавить восстановление."
            } else if delta <= -12 {
                status = .fresh
                headline = "Хорошая переносимость нагрузки (\(Int(delta.rounded()))%)"
                detail = "Тренировки ощущаются легче при том же пульсе – признак адаптации и хорошей свежести."
            }
        } else if avgRPE >= 7.0 && recent.count >= 3 {
            status = .elevatedFatigue
            headline = String(format: "Высокая субъективная тяжесть (ср. %.1f / 10)", avgRPE)
            detail = "Большинство последних тренировок идут на 7+ из 10 – разбавь неделю спокойными сессиями на 4–5 / 10."
        }

        return PerceivedLoadInsight(
            workoutCount: points.count,
            avgRPE: avgRPE,
            recentRpePer100Trimp: recentRatio,
            baselineRpePer100Trimp: baseRatio,
            deltaPercent: deltaPct,
            status: status,
            headline: headline,
            detail: detail,
            recentPoints: Array(points.suffix(14))
        )
    }

    /// Ежедневная понятная рекомендация на основе Recovery, RecoveryDrivers, TSB и баланса зон 80/20.
    public static func buildDailyRecommendation(
        latestPerformance: DailyPerformance?,
        latestBiometrics: DailyBiometrics?,
        zone7d: WeeklyZoneDistribution,
        perceivedLoad: PerceivedLoadInsight,
        profile: AthleteProfile
    ) -> DailyTrainingRecommendation {
        let bounds = PerformanceEngine.heartRateZoneBounds(
            maxHeartRate: profile.maxHeartRate,
            restingHeartRate: profile.restingHeartRate
        )
        let z2Low = bounds.count >= 2 ? bounds[0] : 142
        let z2High = bounds.count >= 2 ? bounds[1] : 156
        let z4Low = bounds.count >= 4 ? bounds[2] : 170
        let z4High = bounds.count >= 4 ? bounds[3] : 184

        var drivers: [ReadinessDriverChip] = []
        var parsedDrivers: RecoveryDrivers?
        if let json = latestPerformance?.recoveryDriversJSON, let data = json.data(using: .utf8) {
            parsedDrivers = try? JSONDecoder().decode(RecoveryDrivers.self, from: data)
        }

        if let sleepMin = latestBiometrics?.sleepTotalMinutes {
            let hrs = sleepMin / 60.0
            let tone: DriverTone = hrs >= 7.3 ? .good : (hrs < 6.5 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "sleep", title: "Сон", value: String(format: "%.1f ч", hrs), tone: tone))
        }
        if let hrv = latestBiometrics?.hrvSDNNMs {
            let z = parsedDrivers?.hrvZScore ?? 0
            let tone: DriverTone = z >= 0.3 ? .good : (z <= -0.6 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "hrv", title: "HRV", value: String(format: "%.0f мс", hrv), tone: tone))
        }
        if let rhr = latestBiometrics?.restingHeartRateBpm {
            let z = parsedDrivers?.rhrZScore ?? 0
            let tone: DriverTone = z <= -0.3 ? .good : (z >= 0.6 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "rhr", title: "Пульс покоя", value: String(format: "%.0f", rhr), tone: tone))
        }
        if let tsb = latestPerformance?.tsb {
            let tone: DriverTone = tsb >= -5 ? .good : (tsb <= -18 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "tsb", title: "Баланс TSB", value: String(format: "%+.1f", tsb), tone: tone))
        }

        let rec = latestPerformance?.recoveryScore ?? 65
        let tsb = latestPerformance?.tsb ?? 0

        if rec < 48 || tsb < -22 {
            return DailyTrainingRecommendation(
                level: .rest,
                headline: "День разгрузки и восстановления",
                suggestedSession: "Полный отдых, растяжка или спокойная прогулка / лёгкий бассейн 30 мин",
                targetHRBand: "до \(z2Low) уд/мин (RPE 2–3)",
                drivers: drivers,
                note: "Накопилась острая усталость (Восстановление \(Int(rec.rounded()))%, TSB \(String(format: "%+.1f", tsb))). 1–2 лёгких дня дадут телу переварить нагрузку и выйти в плюс."
            )
        }

        if rec < 65 || zone7d.hardPercent >= 35 || perceivedLoad.status == .elevatedFatigue {
            return DailyTrainingRecommendation(
                level: .easy,
                headline: "Спокойная аэробная база (Z2)",
                suggestedSession: "Лыжи по ровному, дорожка в горку, эллипс или бег/шаг 40–60 мин",
                targetHRBand: "\(z2Low)–\(z2High) уд/мин (RPE 4–5)",
                drivers: drivers,
                note: zone7d.hardPercent >= 35
                    ? "За последние 7 дней много работы в Z4–Z5 (\(Int(zone7d.hardPercent.rounded()))%). Спокойная Z2 сегодня укрепит базу без лишнего стресса."
                    : "Умеренное восстановление – лучше спокойно поработать над аэробной базой."
            )
        }

        if rec >= 75 && tsb >= -10 {
            return DailyTrainingRecommendation(
                level: .push,
                headline: "Отличный день для ключевой тренировки",
                suggestedSession: "Темповый бег, интервалы или скоростная лыжная тренировка 45–75 мин",
                targetHRBand: "разминка Z2 + работа \(z4Low)–\(z4High) уд/мин (RPE 7–8)",
                drivers: drivers,
                note: "Восстановление высокое (\(Int(rec.rounded()))%) и свежесть в норме – организм готов к развивающей нагрузке."
            )
        }

        return DailyTrainingRecommendation(
            level: .moderate,
            headline: "Рабочая аэробная тренировка",
            suggestedSession: "Спокойный бег, лыжи или силовая 45–60 мин в ровном темпе",
            targetHRBand: "\(z2Low)–\(z2High + 10) уд/мин (RPE 5–6)",
            drivers: drivers,
            note: "Хороший рабочий фон – поддерживай объём без ухода в предельный пульс."
        )
    }

    /// Полная беговая аналитика: недельный объём, тренд темпа/пульса/эффективности и рекорды.
    public static func analyzeRunning(
        workouts: [Workout],
        tracksByWorkoutID: [UUID: WorkoutTrack],
        referenceDate: Date = Date()
    ) -> RunningAnalyticsSummary {
        let runs = workouts
            .filter { !$0.isDeleted && $0.sportType == .running && ($0.distanceMeters ?? 0) >= 500 && $0.durationSec >= 120 }
            .sorted { $0.startDate < $1.startDate }

        let cutoff30 = Calendar.current.date(byAdding: .day, value: -30, to: referenceDate) ?? .distantPast
        let runs30 = runs.filter { $0.startDate >= cutoff30 }

        let km30 = runs30.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let totalDur30 = runs30.reduce(0.0) { $0 + $1.durationSec }
        let avgPace30: Double? = km30 > 0.5 ? totalDur30 / km30 : nil
        let hrs30 = runs30.compactMap(\.avgHeartRate).filter { $0 > 40 }
        let avgHR30: Double? = hrs30.isEmpty ? nil : hrs30.reduce(0, +) / Double(hrs30.count)
        let rpes30 = runs30.compactMap(\.rpe)
        let avgRPE30: Double? = rpes30.isEmpty ? nil : Double(rpes30.reduce(0, +)) / Double(rpes30.count)

        let trendPoints: [RunningTrendPoint] = runs.suffix(40).compactMap { w in
            guard let distM = w.distanceMeters, distM >= 500 else { return nil }
            let km = distM / 1000.0
            let pace = w.durationSec / km
            let speedMps = distM / max(1.0, w.durationSec)
            let eff: Double? = w.avgHeartRate.flatMap { hr in hr > 40 ? (speedMps * 60.0) / hr : nil }
            let hasGPS = (tracksByWorkoutID[w.id]?.gpsPoints.count ?? 0) >= 2
            return RunningTrendPoint(
                id: w.id,
                date: w.startDate,
                distanceKm: km,
                paceSecPerKm: pace,
                avgHeartRate: w.avgHeartRate,
                rpe: w.rpe,
                efficiencyIndex: eff,
                hasGPS: hasGPS
            )
        }

        let effs30 = trendPoints.filter { $0.date >= cutoff30 }.compactMap(\.efficiencyIndex)
        let avgEff30: Double? = effs30.isEmpty ? nil : effs30.reduce(0, +) / Double(effs30.count)

        // Недельный километраж за последние 12 недель
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "dd.MM"

        let currentWeekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: referenceDate)) ?? referenceDate
        var weeklyVolumes: [RunningWeeklyVolume] = []
        for offset in stride(from: -11, through: 0, by: 1) {
            guard let wStart = cal.date(byAdding: .weekOfYear, value: offset, to: currentWeekStart),
                  let wEnd = cal.date(byAdding: .day, value: 7, to: wStart) else { continue }
            let bucket = runs.filter { $0.startDate >= wStart && $0.startDate < wEnd }
            let km = bucket.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
            let min = bucket.reduce(0.0) { $0 + $1.durationSec } / 60.0
            weeklyVolumes.append(RunningWeeklyVolume(
                id: "\(offset)_\(wStart.timeIntervalSince1970)",
                weekStart: wStart,
                label: df.string(from: wStart),
                distanceKm: km,
                durationMin: min,
                runCount: bucket.count
            ))
        }

        // Личные рекорды (лучший средний темп на дистанциях ≥3 км, ≥5 км, ≥10 км + самый длинный забег)
        var records: [RunningRecord] = []
        let recDf = DateFormatter()
        recDf.dateStyle = .medium
        recDf.timeStyle = .none

        if let longest = runs.max(by: { ($0.distanceMeters ?? 0) < ($1.distanceMeters ?? 0) }),
           let dist = longest.distanceMeters {
            records.append(RunningRecord(
                id: "longest",
                title: "Самый длинный забег",
                value: String(format: "%.2f км", dist / 1000.0),
                subtitle: "\(WorkoutExporters.formatDuration(longest.durationSec)) • \(recDf.string(from: longest.startDate))",
                workoutID: longest.id
            ))
        }

        func bestPaceRecord(id: String, title: String, minMeters: Double) {
            let candidates = runs.filter { ($0.distanceMeters ?? 0) >= minMeters }
            guard let best = candidates.min(by: {
                ($0.durationSec / (($0.distanceMeters ?? 1) / 1000.0)) < ($1.durationSec / (($1.distanceMeters ?? 1) / 1000.0))
            }), let dist = best.distanceMeters else { return }
            let pace = best.durationSec / (dist / 1000.0)
            let pm = Int(pace) / 60
            let ps = Int(pace) % 60
            records.append(RunningRecord(
                id: id,
                title: title,
                value: String(format: "%d:%02d /км", pm, ps),
                subtitle: String(format: "%.2f км • %@", dist / 1000.0, recDf.string(from: best.startDate)),
                workoutID: best.id
            ))
        }

        bestPaceRecord(id: "best5k", title: "Лучший темп (5+ км)", minMeters: 4_800)
        bestPaceRecord(id: "best10k", title: "Лучший темп (10+ км)", minMeters: 9_800)
        bestPaceRecord(id: "best3k", title: "Самая быстрая (3+ км)", minMeters: 2_900)

        return RunningAnalyticsSummary(
            totalRuns: runs.count,
            last30DaysKm: km30,
            last30DaysRuns: runs30.count,
            avgPaceSecPerKm30d: avgPace30,
            avgHeartRate30d: avgHR30,
            avgRPE30d: avgRPE30,
            avgEfficiency30d: avgEff30,
            weeklyVolumes: weeklyVolumes,
            trendPoints: trendPoints,
            records: records
        )
    }
}
