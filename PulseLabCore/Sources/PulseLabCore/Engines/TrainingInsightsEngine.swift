import Foundation

// MARK: - Weekly HR Zone Distribution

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

// MARK: - Perceived Load (Manual sRPE vs TRIMP + Foster Monotony)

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
    public let manualCount: Int
    public let estimatedCount: Int
    public let avgRPE: Double?
    public let weeklySessionRPE: Double
    public let weeklyMonotony: Double? // Foster: mean / SD over 7 days (only when SD > 0 & >=3 workouts)
    public let recentRpePer100Trimp: Double?
    public let baselineRpePer100Trimp: Double?
    public let deltaPercent: Double?
    public let status: PerceivedLoadStatus
    public let headline: String
    public let detail: String
    public let recentPoints: [PerceivedLoadPoint]

    public static let empty = PerceivedLoadInsight(
        workoutCount: 0, manualCount: 0, estimatedCount: 0, avgRPE: nil,
        weeklySessionRPE: 0, weeklyMonotony: nil,
        recentRpePer100Trimp: nil, baselineRpePer100Trimp: nil,
        deltaPercent: nil, status: .insufficientData, headline: "Нет данных", detail: "", recentPoints: []
    )
}

// MARK: - Daily Actionable Training Decision ("Стоит ли сегодня бегать / на лыжи?")

public enum PlannedSportChoice: String, CaseIterable, Identifiable, Sendable {
    case auto = "Авто"
    case running = "Бег"
    case ski = "Лыжи"
    case strength = "Зал"

    public var id: String { rawValue }
}

public enum MorningFeeling: String, CaseIterable, Identifiable, Sendable {
    case fresh = "Свежо"
    case normal = "Норм"
    case tired = "Устал"

    public var id: String { rawValue }
}

public enum DecisionConfidence: String, Sendable {
    case high = "Высокая уверенность"
    case medium = "Средняя уверенность"
    case low = "Мало свежих данных"
}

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
    public let expectedOutput: String? // Персональный прогноз темпа или скорости
    public let overnightAlert: String? // Предупреждение по сдвигу 2+ ночных показателей (Vitals)
    public let confidence: DecisionConfidence
    public let drivers: [ReadinessDriverChip]
    public let note: String

    public static let empty = DailyTrainingRecommendation(
        level: .moderate, headline: "Загрузка...", suggestedSession: "", targetHRBand: "",
        expectedOutput: nil, overnightAlert: nil, confidence: .low, drivers: [], note: ""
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
    public let decouplingPercent: Double? // Pa:Hr (only for steady runs >= 35 min with GPS+HR)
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
    public let avgPowerWatts30d: Double?
    public let avgGCTMs30d: Double?
    public let avgVertOscCm30d: Double?
    public let avgStrideM30d: Double?
    public let avgHRR1Min30d: Double?
    public let weeklyVolumes: [RunningWeeklyVolume]
    public let trendPoints: [RunningTrendPoint]
    public let records: [RunningRecord]

    public static let empty = RunningAnalyticsSummary(
        totalRuns: 0, last30DaysKm: 0, last30DaysRuns: 0, avgPaceSecPerKm30d: nil,
        avgHeartRate30d: nil, avgRPE30d: nil, avgEfficiency30d: nil,
        avgPowerWatts30d: nil, avgGCTMs30d: nil, avgVertOscCm30d: nil, avgStrideM30d: nil, avgHRR1Min30d: nil,
        weeklyVolumes: [], trendPoints: [], records: []
    )
}

// MARK: - Engine

public enum TrainingInsightsEngine {

    /// Распределение времени по пульсовым зонам Карвонена (только по тренировкам с реальным HR-треком).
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
                }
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
                statusTitle: "Нет подробных треков пульса",
                advice: "За последние \(days) дн. нет тренировок с детальным треком пульса."
            )
        }

        let easyPct = ((z[0] + z[1]) / total) * 100.0
        let modPct = (z[2] / total) * 100.0
        let hardPct = ((z[3] + z[4]) / total) * 100.0

        let statusTitle: String
        let advice: String
        if hardPct >= 35 {
            statusTitle = "Высокая доля Z4–Z5 (\(Int(hardPct.rounded()))%)"
            advice = "Много интенсивной работы по трекам пульса – добавь спокойные сессии в Z2 для восстановления."
        } else if easyPct >= 65 {
            statusTitle = "Преобладают лёгкие зоны (\(Int(easyPct.rounded()))%)"
            advice = "Наблюдаемое распределение: \(Int(easyPct.rounded()))% Z1–Z2, \(Int(modPct.rounded()))% Z3, \(Int(hardPct.rounded()))% Z4–Z5."
        } else {
            statusTitle = "Смешанное распределение"
            advice = "Z1–Z2: \(Int(easyPct.rounded()))% • Z3: \(Int(modPct.rounded()))% • Z4–Z5: \(Int(hardPct.rounded()))%."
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

    /// Раздельный анализ ручного sRPE (минуты × ручной RPE) vs TRIMP + монотонность Фостера.
    public static func computePerceivedLoadInsight(
        workouts: [Workout],
        referenceDate: Date = Date()
    ) -> PerceivedLoadInsight {
        let cutoff60 = Calendar.current.date(byAdding: .day, value: -60, to: referenceDate) ?? .distantPast
        let cutoff14 = Calendar.current.date(byAdding: .day, value: -14, to: referenceDate) ?? .distantPast
        let cutoff7 = Calendar.current.date(byAdding: .day, value: -7, to: referenceDate) ?? .distantPast

        let recent60 = workouts.filter { !$0.isDeleted && $0.effectiveIncludeInTrainingLoad && $0.startDate >= cutoff60 }
        let estimatedCount = recent60.filter { $0.rpe != nil && $0.rpeIsEstimated == true }.count

        // Внутренняя субъективная нагрузка считается ТОЛЬКО по ручным оценкам RPE (не по оценкам Apple!)
        let manualPoints: [PerceivedLoadPoint] = recent60
            .compactMap { w in
                guard let rpe = w.rpe, rpe >= 1, rpe <= 10, w.rpeIsEstimated != true else { return nil }
                return PerceivedLoadPoint(
                    id: w.id,
                    date: w.startDate,
                    sportType: w.sportType,
                    trimp: w.trimp ?? 0,
                    rpe: rpe,
                    sessionRPE: (w.durationSec / 60.0) * Double(rpe)
                )
            }
            .sorted { $0.date < $1.date }

        let manual7d = manualPoints.filter { $0.date >= cutoff7 }
        let weeklySRPE = manual7d.map(\.sessionRPE).reduce(0, +)

        // Монотонность Фостера (mean / SD дневного sRPE за 7 дней, включая дни отдыха = 0)
        var monotony: Double? = nil
        if manual7d.count >= 3 {
            let cal = Calendar.current
            var daily = [Double](repeating: 0, count: 7)
            for pt in manual7d {
                let daysAgo = cal.dateComponents([.day], from: cal.startOfDay(for: pt.date), to: cal.startOfDay(for: referenceDate)).day ?? 0
                if daysAgo >= 0 && daysAgo < 7 {
                    daily[daysAgo] += pt.sessionRPE
                }
            }
            let mean = daily.reduce(0, +) / 7.0
            let variance = daily.reduce(0.0) { $0 + pow($1 - mean, 2) } / 7.0
            let sd = sqrt(variance)
            if sd > 1.0 && mean > 0 {
                monotony = mean / sd
            }
        }

        guard !manualPoints.isEmpty else {
            return PerceivedLoadInsight(
                workoutCount: 0,
                manualCount: 0,
                estimatedCount: estimatedCount,
                avgRPE: nil,
                weeklySessionRPE: 0,
                weeklyMonotony: nil,
                recentRpePer100Trimp: nil,
                baselineRpePer100Trimp: nil,
                deltaPercent: nil,
                status: .insufficientData,
                headline: "Пока нет ручных оценок RPE",
                detail: estimatedCount > 0
                    ? "В базе \(estimatedCount) расчётных оценок Apple (они не смешиваются с твоими ощущениями). Выставляй тяжесть 1–10 вручную после тренировок."
                    : "Отмечай тяжесть 1–10 на Apple Watch после тренировок, чтобы отслеживать ручной sRPE.",
                recentPoints: []
            )
        }

        let avgRPE = Double(manualPoints.map(\.rpe).reduce(0, +)) / Double(manualPoints.count)
        let trimpPaired = manualPoints.filter { $0.trimp >= 8 }
        let recent = trimpPaired.filter { $0.date >= cutoff14 }
        let baseline = trimpPaired.filter { $0.date < cutoff14 }

        func rpeRatio(_ arr: [PerceivedLoadPoint]) -> Double? {
            guard arr.count >= 2 else { return nil }
            let sumSessionRPE = arr.map(\.sessionRPE).reduce(0, +)
            let sumTrimp = arr.map(\.trimp).reduce(0, +)
            guard sumTrimp > 10 else { return nil }
            return (sumSessionRPE / sumTrimp) * 10.0
        }

        let recentRatio = rpeRatio(recent)
        let baseRatio = rpeRatio(baseline) ?? rpeRatio(trimpPaired)

        var deltaPct: Double? = nil
        var status: PerceivedLoadStatus = .balanced
        var headline = "Ощущения соответствуют пульсу"
        var detail = String(format: "Ручной sRPE за 7 дн.: %.0f ед. • средний RPE %.1f / 10 (%d ручных оценок).", weeklySRPE, avgRPE, manualPoints.count)

        if let r = recentRatio, let b = baseRatio, b > 0, baseline.count >= 3 {
            let delta = ((r - b) / b) * 100.0
            deltaPct = delta
            if delta >= 15 {
                status = .elevatedFatigue
                headline = "Ощущается тяжелее обычного (+\(Int(delta.rounded()))%)"
                detail = "При привычном пульсе субъективная тяжесть выросла – возможна накопленная усталость."
            } else if delta <= -12 {
                status = .fresh
                headline = "Хорошая переносимость нагрузки (\(Int(delta.rounded()))%)"
                detail = "Тренировки ощущаются легче при том же пульсе – признак адаптации."
            }
        } else if avgRPE >= 7.0 && recent.count >= 3 {
            status = .elevatedFatigue
            headline = String(format: "Высокая тяжесть последних тренировок (ср. %.1f / 10)", avgRPE)
            detail = "Большинство последних тренировок идут на 7+ из 10 – добавь спокойные дни."
        }

        return PerceivedLoadInsight(
            workoutCount: manualPoints.count,
            manualCount: manualPoints.count,
            estimatedCount: estimatedCount,
            avgRPE: avgRPE,
            weeklySessionRPE: weeklySRPE,
            weeklyMonotony: monotony,
            recentRpePer100Trimp: recentRatio,
            baselineRpePer100Trimp: baseRatio,
            deltaPercent: deltaPct,
            status: status,
            headline: headline,
            detail: detail,
            recentPoints: Array(manualPoints.suffix(14))
        )
    }

    /// Интерактивный вердикт дня: «Стоит ли сегодня бегать / на лыжи?» с учётом плана, самочувствия, ночных Vitals, серии тяжёлых дней и погоды.
    public static func buildTodayDecision(
        plannedSport: PlannedSportChoice,
        feeling: MorningFeeling,
        workouts: [Workout],
        dailyPerformance: [DailyPerformance],
        dailyBiometrics: [DailyBiometrics],
        zone7d: WeeklyZoneDistribution,
        perceivedLoad: PerceivedLoadInsight,
        todayForecast: GlideForecast?,
        runningSummary: RunningAnalyticsSummary,
        profile: AthleteProfile,
        referenceDate: Date = Date()
    ) -> DailyTrainingRecommendation {
        let bounds = PerformanceEngine.heartRateZoneBounds(
            maxHeartRate: profile.maxHeartRate,
            restingHeartRate: profile.restingHeartRate
        )
        let z2Low = bounds.count >= 2 ? bounds[0] : 142
        let z2High = bounds.count >= 2 ? bounds[1] : 156
        let z4Low = bounds.count >= 4 ? bounds[2] : 170
        let z4High = bounds.count >= 4 ? bounds[3] : 184

        // Свежесть ночной биометрии (не старше 36 часов)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let todayKey = df.string(from: referenceDate)
        let yesterdayKey = df.string(from: Calendar.current.date(byAdding: .day, value: -1, to: referenceDate) ?? referenceDate)

        let latestBio = dailyBiometrics.last(where: { $0.dateKey == todayKey || $0.dateKey == yesterdayKey })
        let baseline30 = Array(dailyBiometrics.suffix(30))
        let latestPerf = dailyPerformance.last

        func median(_ vals: [Double]) -> Double? {
            guard !vals.isEmpty else { return nil }
            let s = vals.sorted()
            return s[s.count / 2]
        }

        let baseHRV = median(baseline30.compactMap(\.effectiveHRVMs))
        let baseRHR = median(baseline30.compactMap(\.restingHeartRateBpm))
        let baseResp = median(baseline30.compactMap(\.respiratoryRate))

        var drivers: [ReadinessDriverChip] = []
        var overnightShiftReasons: [String] = []
        var availableSignals = 0

        if let sleepMin = latestBio?.sleepTotalMinutes {
            availableSignals += 1
            let hrs = sleepMin / 60.0
            let tone: DriverTone = hrs >= 7.2 ? .good : (hrs < 6.3 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "sleep", title: "Сон", value: String(format: "%.1f ч", hrs), tone: tone))
            if hrs < 6.2 { overnightShiftReasons.append(String(format: "мало сна (%.1f ч)", hrs)) }
        }
        if let hrv = latestBio?.effectiveHRVMs {
            availableSignals += 1
            let label = latestBio?.usesRMSSD == true ? "RMSSD" : "HRV"
            var tone: DriverTone = .neutral
            if let b = baseHRV, b > 0 {
                let pct = ((hrv - b) / b) * 100.0
                if pct <= -15 { tone = .warn; overnightShiftReasons.append("\(label) ниже нормы") }
                else if pct >= 10 { tone = .good }
            }
            drivers.append(ReadinessDriverChip(id: "hrv", title: label, value: String(format: "%.0f мс", hrv), tone: tone))
        }
        if let rhr = latestBio?.restingHeartRateBpm {
            availableSignals += 1
            var tone: DriverTone = .neutral
            if let b = baseRHR {
                if rhr >= b + 4.0 { tone = .warn; overnightShiftReasons.append("RHR +\(Int((rhr - b).rounded()))") }
                else if rhr <= b - 2.0 { tone = .good }
            }
            drivers.append(ReadinessDriverChip(id: "rhr", title: "Пульс покоя", value: String(format: "%.0f", rhr), tone: tone))
        }
        if let tempDelta = latestBio?.wristTempDeltaC {
            availableSignals += 1
            let tone: DriverTone = tempDelta >= 0.45 ? .warn : .neutral
            drivers.append(ReadinessDriverChip(id: "temp", title: "Запястье", value: String(format: "%+.1f °C", tempDelta), tone: tone))
            if tempDelta >= 0.45 { overnightShiftReasons.append(String(format: "температура %+.1f °C", tempDelta)) }
        }
        if let resp = latestBio?.respiratoryRate {
            availableSignals += 1
            var tone: DriverTone = .neutral
            if let b = baseResp, resp >= b + 1.5 {
                tone = .warn
                overnightShiftReasons.append("учащённое дыхание")
            }
            drivers.append(ReadinessDriverChip(id: "resp", title: "Дыхание", value: String(format: "%.1f /мин", resp), tone: tone))
        }

        // Проверяем серию тяжёлых дней подряд (вчера + позавчера)
        let cal = Calendar.current
        let yesterdayStart = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: referenceDate)) ?? referenceDate
        let twoDaysAgoStart = cal.date(byAdding: .day, value: -2, to: cal.startOfDay(for: referenceDate)) ?? referenceDate
        let todayStart = cal.startOfDay(for: referenceDate)

        func isHardDay(_ start: Date, _ end: Date) -> Bool {
            let dayWorkouts = workouts.filter { !$0.isDeleted && $0.effectiveIncludeInTrainingLoad && $0.startDate >= start && $0.startDate < end }
            let dayTrimp = dayWorkouts.compactMap(\.trimp).reduce(0, +)
            let maxManualRPE = dayWorkouts.filter { $0.rpeIsEstimated != true }.compactMap(\.rpe).max() ?? 0
            return dayTrimp >= 90 || maxManualRPE >= 7
        }
        let hardYesterday = isHardDay(yesterdayStart, todayStart)
        let hardTwoDaysAgo = isHardDay(twoDaysAgoStart, yesterdayStart)
        let consecutiveHardDays = (hardYesterday ? 1 : 0) + ((hardYesterday && hardTwoDaysAgo) ? 1 : 0)

        if let tsb = latestPerf?.tsb {
            let tone: DriverTone = tsb >= -5 ? .good : (tsb <= -20 ? .warn : .neutral)
            drivers.append(ReadinessDriverChip(id: "tsb", title: "Баланс TSB", value: String(format: "%+.1f", tsb), tone: tone))
        }

        let confidence: DecisionConfidence = availableSignals >= 3 ? .high : (availableSignals >= 1 ? .medium : .low)
        let overnightAlert: String? = overnightShiftReasons.count >= 2
            ? "Ночной сдвиг по \(overnightShiftReasons.count) сигналам (\(overnightShiftReasons.joined(separator: ", "))) – лучше снизить нагрузку и прислушаться к самочувствию."
            : nil

        // Персональный прогноз темпа бега / скорости лыж по прошлым похожим тренировкам
        let expectedRunPace: String? = runningSummary.avgPaceSecPerKm30d.map { p in
            let lo = Int(p - 8), hi = Int(p + 12)
            return String(format: "Ожидаемый темп бега: %d:%02d–%d:%02d /км", lo / 60, lo % 60, hi / 60, hi % 60)
        }
        let skiWorkouts = workouts.filter { !$0.isDeleted && $0.sportType.isSki && ($0.distanceMeters ?? 0) >= 3000 && $0.durationSec >= 600 }
        let avgSkiKmh: Double? = skiWorkouts.isEmpty ? nil : skiWorkouts.prefix(8).map { (($0.distanceMeters ?? 0) / $0.durationSec) * 3.6 }.reduce(0, +) / Double(min(8, skiWorkouts.count))
        let expectedSkiSpeed: String? = avgSkiKmh.map { s in
            let weatherFactor: Double = {
                guard let score = todayForecast?.glideScore else { return 1.0 }
                if score >= 85 { return 1.05 }
                if score <= 55 { return 0.90 }
                return 1.0
            }()
            let adj = s * weatherFactor
            return String(format: "Ожидаемая скорость на лыжах: %.1f–%.1f км/ч", adj - 0.6, adj + 0.6)
        }

        let tsb = latestPerf?.tsb ?? 0
        let skiWeatherGood = (todayForecast?.glideScore ?? 0) >= 75 && (todayForecast?.temperatureC ?? 10) <= 1.0

        // Итоговое решение с учётом самочувствия, ночных Vitals, серии тяжёлых дней и выбора спорта
        if feeling == .tired || overnightShiftReasons.count >= 2 || consecutiveHardDays >= 2 || tsb <= -24 {
            let why = feeling == .tired ? "ты отметил усталость" :
                (overnightShiftReasons.count >= 2 ? "сдвинулись ночные показатели" :
                (consecutiveHardDays >= 2 ? "уже 2 тяжёлых дня подряд" : "накопилась острая нагрузка"))
            return DailyTrainingRecommendation(
                level: .rest,
                headline: "Сегодня лучше разгрузка или отдых",
                suggestedSession: "Полный отдых, растяжка, спокойная прогулка 30 мин или лёгкий бассейн",
                targetHRBand: "до \(z2Low) уд/мин (RPE 2–3)",
                expectedOutput: nil,
                overnightAlert: overnightAlert,
                confidence: confidence,
                drivers: drivers,
                note: "Причина: \(why). Один спокойный день даст телу переварить нагрузку и завтра вернуться сильнее."
            )
        }

        let needEasyDay = zone7d.hardPercent >= 35 || hardYesterday || perceivedLoad.status == .elevatedFatigue || overnightShiftReasons.count == 1
        if needEasyDay {
            let (headline, session, output): (String, String, String?) = {
                switch plannedSport {
                case .running:
                    return (
                        "Бег – только спокойно (бег/шаг или Z2)",
                        "35–45 мин: держи пульс ниже \(z2High + 4), на подъёмах переходи на быстрый шаг",
                        expectedRunPace
                    )
                case .ski:
                    return (
                        "Лыжи – спокойная база по ровному",
                        "50–65 мин ровным ходом без штурма подъёмов",
                        expectedSkiSpeed
                    )
                case .strength:
                    return (
                        "Зал – умеренная силовая / техника",
                        "40–50 мин без отказных подходов + мобильность",
                        nil
                    )
                case .auto:
                    if skiWeatherGood {
                        return (
                            "Хороший день для спокойных лыж",
                            "50–60 мин по ровному рельефу (скольжение \(todayForecast?.glideScore ?? 80)/100)",
                            expectedSkiSpeed
                        )
                    }
                    return (
                        "Спокойная аэробная база (Z2)",
                        "Дорожка в горку, эллипс, спокойные лыжи или бег/шаг 40–50 мин",
                        expectedRunPace
                    )
                }
            }()
            return DailyTrainingRecommendation(
                level: .easy,
                headline: headline,
                suggestedSession: session,
                targetHRBand: "\(z2Low)–\(z2High) уд/мин (RPE 4–5)",
                expectedOutput: output,
                overnightAlert: overnightAlert,
                confidence: confidence,
                drivers: drivers,
                note: confidence == .low
                    ? "Свежих данных сна/HRV пока нет – ориентируйся на разговорный темп без одышки."
                    : "Вчера была плотная работа или много Z4 за неделю – сегодня укрепляем базу без лишнего стресса."
            )
        }

        if feeling == .fresh && tsb >= -12 && overnightShiftReasons.isEmpty {
            let (headline, session, output): (String, String, String?) = {
                switch plannedSport {
                case .running:
                    return (
                        "Отличный день для бега (темп / интервалы)",
                        "Разминка 15 мин + 20–25 мин в темпе или 4×4 мин + заминка 10 мин",
                        expectedRunPace
                    )
                case .ski:
                    return (
                        "Отличный день для скоростных лыж",
                        "60–75 мин: ровный темп + ускорения в подъёмы",
                        expectedSkiSpeed
                    )
                case .strength:
                    return (
                        "Отличный день для силовой",
                        "50–60 мин: базовые упражнения и кор для лыж/бега",
                        nil
                    )
                case .auto:
                    if skiWeatherGood {
                        return (
                            "Идеально для лыж сегодня",
                            "60–75 мин (на трассе \(String(format: "%+.0f °C", todayForecast?.temperatureC ?? -3)), скольжение \(todayForecast?.glideScore ?? 85)/100)",
                            expectedSkiSpeed
                        )
                    }
                    return (
                        "Готов к ключевой тренировке",
                        "Темповый бег 45–55 мин, интервалы или плотная лыжная сессия",
                        expectedRunPace
                    )
                }
            }()
            return DailyTrainingRecommendation(
                level: .push,
                headline: headline,
                suggestedSession: session,
                targetHRBand: "работа \(z4Low)–\(z4High) уд/мин (RPE 7–8)",
                expectedOutput: output,
                overnightAlert: overnightAlert,
                confidence: confidence,
                drivers: drivers,
                note: "Свежее самочувствие и ровные ночные показатели – организм готов к развивающей работе."
            )
        }

        // Стандартный рабочий день (.moderate)
        let (headline, session, output): (String, String, String?) = {
            switch plannedSport {
            case .running:
                return ("Можно бегать в рабочем ритме", "40–50 мин в комфортном темпе без ухода в максимум", expectedRunPace)
            case .ski:
                return ("Хороший рабочий день для лыж", "55–70 мин ровным темпом", expectedSkiSpeed)
            case .strength:
                return ("Рабочая силовая тренировка", "45–55 мин в обычном режиме", nil)
            case .auto:
                if skiWeatherGood {
                    return ("Хороший день для лыж", "55–70 мин (скольжение \(todayForecast?.glideScore ?? 80)/100)", expectedSkiSpeed)
                }
                return ("Рабочая аэробная тренировка", "Бег 40–50 мин, лыжи или зал в ровном темпе", expectedRunPace)
            }
        }()

        return DailyTrainingRecommendation(
            level: .moderate,
            headline: headline,
            suggestedSession: session,
            targetHRBand: "\(z2Low)–\(z2High + 10) уд/мин (RPE 5–6)",
            expectedOutput: output,
            overnightAlert: overnightAlert,
            confidence: confidence,
            drivers: drivers,
            note: confidence == .low
                ? "Ночные данные за сегодня не подтянулись – совет опирается на твоё самочувствие и историю тренировок."
                : "Ровный рабочий фон – поддерживай объём в комфортной зоне."
        )
    }

    /// Аэробный дрейф Pa:Hr для длительных ровных пробежек (>= 35 мин с GPS и HR).
    public static func computeRunningDecoupling(gpsPoints: [GPSPoint], hrPoints: [HRPoint]) -> Double? {
        guard gpsPoints.count >= 60, hrPoints.count >= 30 else { return nil }
        let sortedGPS = gpsPoints.sorted { $0.offsetSec < $1.offsetSec }
        let sortedHR = hrPoints.filter { $0.bpm > 40 && $0.bpm < 230 }.sorted { $0.offsetSec < $1.offsetSec }
        guard let firstT = sortedGPS.first?.offsetSec, let lastT = sortedGPS.last?.offsetSec else { return nil }
        let totalDur = lastT - firstT
        guard totalDur >= 35 * 60 else { return nil } // Только длительные пробежки от 35 мин

        // Отбрасываем первые 5 мин разминки
        let steadyStart = firstT + 300
        let midT = steadyStart + (lastT - steadyStart) / 2.0

        func halfEF(from t0: Double, to t1: Double) -> Double? {
            let pts = sortedGPS.filter { $0.offsetSec >= t0 && $0.offsetSec <= t1 }
            guard pts.count >= 10 else { return nil }
            var dist = 0.0
            var moveSec = 0.0
            for i in 1..<pts.count {
                let dt = pts[i].offsetSec - pts[i - 1].offsetSec
                guard dt > 0 && dt <= 12 else { continue }
                let d = haversineMeters(
                    lat1: pts[i - 1].latitude, lon1: pts[i - 1].longitude,
                    lat2: pts[i].latitude, lon2: pts[i].longitude
                )
                if d / dt >= 1.2 { // бег > 1.2 м/с
                    dist += d
                    moveSec += dt
                }
            }
            guard moveSec >= 300 else { return nil }
            let hrs = sortedHR.filter { $0.offsetSec >= t0 && $0.offsetSec <= t1 }.map(\.bpm)
            guard hrs.count >= 5 else { return nil }
            let avgHR = hrs.reduce(0, +) / Double(hrs.count)
            guard avgHR > 40 else { return nil }
            return (dist / moveSec) / avgHR
        }

        guard let ef1 = halfEF(from: steadyStart, to: midT),
              let ef2 = halfEF(from: midT, to: lastT),
              ef1 > 0 else { return nil }
        return ((ef1 - ef2) / ef1) * 100.0
    }

    private static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) +
            cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    /// Полная беговая аналитика: недельный объём, тренд, Pa:Hr, биомеханика Apple Watch и рекорды.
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

        func avg(_ vals: [Double]) -> Double? {
            vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
        }

        let km30 = runs30.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let totalDur30 = runs30.reduce(0.0) { $0 + $1.durationSec }
        let avgPace30: Double? = km30 > 0.5 ? totalDur30 / km30 : nil
        let avgHR30 = avg(runs30.compactMap(\.avgHeartRate).filter { $0 > 40 })
        let manualRPEs30 = runs30.filter { $0.rpeIsEstimated != true }.compactMap(\.rpe).map(Double.init)
        let avgRPE30 = avg(manualRPEs30)

        let trendPoints: [RunningTrendPoint] = runs.suffix(40).compactMap { w in
            guard let distM = w.distanceMeters, distM >= 500 else { return nil }
            let km = distM / 1000.0
            let pace = w.durationSec / km
            let speedMps = distM / max(1.0, w.durationSec)
            let eff: Double? = w.avgHeartRate.flatMap { hr in hr > 40 ? (speedMps * 60.0) / hr : nil }
            let track = tracksByWorkoutID[w.id]
            let hasGPS = (track?.gpsPoints.count ?? 0) >= 2
            let decoupling = track.flatMap { computeRunningDecoupling(gpsPoints: $0.gpsPoints, hrPoints: $0.hrPoints) }
            return RunningTrendPoint(
                id: w.id,
                date: w.startDate,
                distanceKm: km,
                paceSecPerKm: pace,
                avgHeartRate: w.avgHeartRate,
                rpe: w.rpeIsEstimated == true ? nil : w.rpe,
                efficiencyIndex: eff,
                decouplingPercent: decoupling,
                hasGPS: hasGPS
            )
        }

        let avgEff30 = avg(trendPoints.filter { $0.date >= cutoff30 }.compactMap(\.efficiencyIndex))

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
            records.append(RunningRecord(
                id: id,
                title: title,
                value: String(format: "%d:%02d /км", Int(pace) / 60, Int(pace) % 60),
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
            avgPowerWatts30d: avg(runs30.compactMap(\.avgRunningPowerWatts)),
            avgGCTMs30d: avg(runs30.compactMap(\.avgGroundContactTimeMs)),
            avgVertOscCm30d: avg(runs30.compactMap(\.avgVerticalOscillationCm)),
            avgStrideM30d: avg(runs30.compactMap(\.avgStrideLengthM)),
            avgHRR1Min30d: avg(runs30.compactMap(\.heartRateRecovery1Min)),
            weeklyVolumes: weeklyVolumes,
            trendPoints: trendPoints,
            records: records
        )
    }
}
