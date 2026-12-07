import Foundation

public enum ProgressHorizon: String, CaseIterable, Identifiable, Sendable {
    case sixMonths = "6 мес."
    case oneYear = "1 год"
    case threeYears = "3 года"
    case allTime = "Всё время"

    public var id: String { rawValue }

    public func startDate(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .sixMonths: return calendar.date(byAdding: .month, value: -6, to: now)
        case .oneYear: return calendar.date(byAdding: .year, value: -1, to: now)
        case .threeYears: return calendar.date(byAdding: .year, value: -3, to: now)
        case .allTime: return nil
        }
    }
}

public struct MonthlyProgressPoint: Identifiable, Codable, Equatable, Sendable {
    public var id: String { monthKey }
    public let monthKey: String          // "YYYY-MM"
    public let displayLabel: String      // "Янв 25"
    public let workoutCount: Int
    public let qualifiedCount: Int       // кол-во тренировок с валидными дистанцией и пульсом
    public let totalDistanceKm: Double
    public let totalDurationHours: Double
    public let activeWeeks: Int
    public let medianSpeedKmh: Double?
    public let medianPaceSecPerKm: Double?
    public let medianEfficiency: Double? // (speedMps * 60) / avgHR — метров/мин на 1 удар пульса
    public let medianAvgHR: Double?
    public let avgSleepHours: Double?
    public let medianRHR: Double?
    public let avgVO2Max: Double?
}

public struct ProgressInsight: Identifiable, Codable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let detail: String
    public let isPositive: Bool?
}

public struct LongTermProgressReport: Codable, Equatable, Sendable {
    public let sportLabel: String
    public let totalWorkouts: Int
    public let totalDistanceKm: Double
    public let totalHours: Double
    public let avgWorkoutsPerWeek: Double
    public let efficiencyChangePercent: Double?
    public let speedOrPaceChangeText: String?
    public let monthlyPoints: [MonthlyProgressPoint]
    public let insights: [ProgressInsight]
}

/// Движок анализа многолетнего прогресса по лыжам и бегу (месяц к месяцу, год к году, факторы влияния).
public enum LongTermProgressEngine {
    public static func buildReport(
        workouts: [Workout],
        biometrics: [DailyBiometrics],
        sport: SportType,
        horizon: ProgressHorizon,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LongTermProgressReport {
        let startCutoff = horizon.startDate(from: now, calendar: calendar) ?? .distantPast
        let filtered = workouts
            .filter { !$0.isDeleted && matchesSport($0.sportType, target: sport) && $0.startDate >= startCutoff }
            .sorted { $0.startDate < $1.startDate }

        let monthDF = DateFormatter()
        monthDF.dateFormat = "yyyy-MM"
        monthDF.locale = Locale(identifier: "en_US_POSIX")
        monthDF.timeZone = calendar.timeZone

        let labelDF = DateFormatter()
        labelDF.dateFormat = "LLL yy"
        labelDF.locale = Locale(identifier: "ru_RU")
        labelDF.timeZone = calendar.timeZone

        let bioByMonth = Dictionary(grouping: biometrics) { String($0.dateKey.prefix(7)) }
        let grouped = Dictionary(grouping: filtered) { monthDF.string(from: $0.startDate) }
        let sortedKeys = grouped.keys.sorted()

        var points: [MonthlyProgressPoint] = []
        for key in sortedKeys {
            guard let items = grouped[key], !items.isEmpty else { continue }
            let distKm = items.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
            let durHours = items.reduce(0.0) { $0 + $1.durationSec } / 3600.0
            let weeks = Set(items.map {
                let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: $0.startDate)
                return "\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
            }).count

            var speedsKmh: [Double] = []
            var pacesSecPerKm: [Double] = []
            var efficiencies: [Double] = []
            var hrs: [Double] = []

            for w in items {
                let dur = w.movingDurationSec ?? w.durationSec
                if let dist = w.distanceMeters, dist >= 500, dur >= 180 {
                    let speedMps = dist / dur
                    if speedMps > 0.5 && speedMps < 15.0 {
                        speedsKmh.append(speedMps * 3.6)
                        pacesSecPerKm.append(1000.0 / speedMps)
                        if let hr = w.avgHeartRate, hr > 70 && hr < 220 {
                            efficiencies.append((speedMps * 60.0) / hr)
                        }
                    }
                }
                if let hr = w.avgHeartRate, hr > 70 && hr < 220 {
                    hrs.append(hr)
                }
            }

            let monthBio = bioByMonth[key] ?? []
            let sleeps = monthBio.compactMap(\.sleepTotalMinutes).map { $0 / 60.0 }
            let rhrs = monthBio.compactMap(\.restingHeartRateBpm)
            let vo2s = monthBio.compactMap(\.vo2Max)

            let label = items.first.map { labelDF.string(from: $0.startDate) } ?? key
            points.append(MonthlyProgressPoint(
                monthKey: key,
                displayLabel: label,
                workoutCount: items.count,
                qualifiedCount: efficiencies.count,
                totalDistanceKm: distKm,
                totalDurationHours: durHours,
                activeWeeks: weeks,
                medianSpeedKmh: median(speedsKmh),
                medianPaceSecPerKm: median(pacesSecPerKm),
                medianEfficiency: median(efficiencies),
                medianAvgHR: median(hrs),
                avgSleepHours: sleeps.isEmpty ? nil : sleeps.reduce(0, +) / Double(sleeps.count),
                medianRHR: median(rhrs),
                avgVO2Max: vo2s.isEmpty ? nil : vo2s.reduce(0, +) / Double(vo2s.count)
            ))
        }

        let totalDistKm = filtered.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let totalHours = filtered.reduce(0.0) { $0 + $1.durationSec } / 3600.0
        let spanWeeks: Double = {
            guard let first = filtered.first?.startDate, let last = filtered.last?.startDate else { return 1 }
            return max(1.0, last.timeIntervalSince(first) / (7 * 86_400.0))
        }()
        let avgPerWeek = Double(filtered.count) / spanWeeks

        // Сравнение раннего и недавнего периодов (минимум 2 месяца с данными эффективности)
        let qualifiedMonths = points.filter { $0.medianEfficiency != nil && $0.qualifiedCount >= 1 }
        var effChangePct: Double? = nil
        var speedText: String? = nil
        var insights: [ProgressInsight] = []

        if qualifiedMonths.count >= 2 {
            let split = max(1, qualifiedMonths.count / 2)
            let early = Array(qualifiedMonths.prefix(split))
            let recent = Array(qualifiedMonths.suffix(qualifiedMonths.count - split))

            if let e1 = median(early.compactMap(\.medianEfficiency)),
               let e2 = median(recent.compactMap(\.medianEfficiency)), e1 > 0 {
                let pct = ((e2 - e1) / e1) * 100.0
                effChangePct = pct
                let n1 = early.reduce(0) { $0 + $1.qualifiedCount }
                let n2 = recent.reduce(0) { $0 + $1.qualifiedCount }

                if pct >= 2.0 {
                    insights.append(ProgressInsight(
                        title: String(format: "Аэробная форма выросла на +%.1f%%", pct),
                        detail: "При том же пульсе ты двигаешься быстрее, чем раньше (сравнение \(n2) недавних тренировок против \(n1) более ранних).",
                        isPositive: true
                    ))
                } else if pct <= -2.0 {
                    insights.append(ProgressInsight(
                        title: String(format: "Эффективность снизилась на %.1f%%", pct),
                        detail: "Скорость на удар пульса ниже раннего периода (\(n2) против \(n1) трен.). Проверь накопленную усталость, перерывы или погоду.",
                        isPositive: false
                    ))
                } else {
                    insights.append(ProgressInsight(
                        title: "Форма стабильная",
                        detail: "Эффективность (скорость на пульс) держится на прежнем уровне (\(n2) недавних трен. против \(n1) ранних).",
                        isPositive: nil
                    ))
                }
            }

            if sport == .running {
                if let p1 = median(early.compactMap(\.medianPaceSecPerKm)),
                   let p2 = median(recent.compactMap(\.medianPaceSecPerKm)) {
                    let diffSec = Int((p1 - p2).rounded())
                    if diffSec >= 5 {
                        speedText = "Темп быстрее на \(diffSec) с/км"
                    } else if diffSec <= -5 {
                        speedText = "Темп медленнее на \(abs(diffSec)) с/км"
                    } else {
                        speedText = "Темп стабильный"
                    }
                }
            } else if let s1 = median(early.compactMap(\.medianSpeedKmh)),
                      let s2 = median(recent.compactMap(\.medianSpeedKmh)) {
                let diff = s2 - s1
                speedText = String(format: "%+.1f км/ч (%.1f → %.1f)", diff, s1, s2)
            }

            // Корреляция с объёмом и регулярностью
            let avgKmEarly = early.map(\.totalDistanceKm).reduce(0, +) / Double(early.count)
            let avgKmRecent = recent.map(\.totalDistanceKm).reduce(0, +) / Double(recent.count)
            if avgKmEarly > 5 {
                let volDelta = ((avgKmRecent - avgKmEarly) / avgKmEarly) * 100.0
                if abs(volDelta) >= 15 {
                    insights.append(ProgressInsight(
                        title: String(format: "Месячный объём изменился на %+.0f%%", volDelta),
                        detail: String(format: "В среднем %.0f км/мес сейчас против %.0f км/мес ранее (наблюдаемая связь, не единственная причина).", avgKmRecent, avgKmEarly),
                        isPositive: volDelta > 0
                    ))
                }
            }

            // Корреляция со сном и пульсом покоя
            let sleepEarly = early.compactMap(\.avgSleepHours)
            let sleepRecent = recent.compactMap(\.avgSleepHours)
            if !sleepEarly.isEmpty && !sleepRecent.isEmpty {
                let s1 = sleepEarly.reduce(0, +) / Double(sleepEarly.count)
                let s2 = sleepRecent.reduce(0, +) / Double(sleepRecent.count)
                if abs(s2 - s1) >= 0.3 {
                    insights.append(ProgressInsight(
                        title: String(format: "Сон: %.1f ч сейчас vs %.1f ч ранее", s2, s1),
                        detail: "Разница в длительности сна часто идёт параллельно с изменением эффективности и пульса покоя.",
                        isPositive: s2 > s1
                    ))
                }
            }

            let rhrEarly = median(early.compactMap(\.medianRHR))
            let rhrRecent = median(recent.compactMap(\.medianRHR))
            if let r1 = rhrEarly, let r2 = rhrRecent, abs(r2 - r1) >= 2.0 {
                insights.append(ProgressInsight(
                    title: String(format: "Пульс покоя: %.0f → %.0f уд/мин", r1, r2),
                    detail: r2 < r1
                        ? "Снижение пульса покоя обычно сопровождает рост аэробной базы."
                        : "Повышенный пульс покоя может сопровождать накопленную усталость или стресс.",
                    isPositive: r2 < r1
                ))
            }
        } else if !filtered.isEmpty {
            insights.append(ProgressInsight(
                title: "Нужно больше данных для тренда",
                detail: "Загрузи историю за 1–3 года в Настройках, чтобы сравнить разные сезоны и увидеть, что влияет на прогресс.",
                isPositive: nil
            ))
        }

        return LongTermProgressReport(
            sportLabel: sport.displayName,
            totalWorkouts: filtered.count,
            totalDistanceKm: totalDistKm,
            totalHours: totalHours,
            avgWorkoutsPerWeek: avgPerWeek,
            efficiencyChangePercent: effChangePct,
            speedOrPaceChangeText: speedText,
            monthlyPoints: points,
            insights: insights
        )
    }

    private static func matchesSport(_ a: SportType, target: SportType) -> Bool {
        if target == .skiSkate { return a.isSki }
        if target == .swimPool { return a.isSwim }
        return a == target
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) / 2.0 : s[mid]
    }
}
