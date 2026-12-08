import SwiftUI
import Charts
import PulseLabCore

public struct DashboardView: View {
    let store: PulseLabStore

    private var latestPerf: DailyPerformance? { store.dailyPerformance.last }
    private var latestBio: DailyBiometrics? { store.dailyBiometrics.last }

    private var last7DaysBySport: [(title: String, value: String, icon: String, tint: Color)] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        let recent = store.workouts.filter { !$0.isDeleted && $0.startDate >= cutoff }
        let runKm = recent.filter { $0.sportType == .running }.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let skiKm = recent.filter { $0.sportType.isSki }.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let strengthMin = recent.filter { $0.sportType == .strength }.reduce(0.0) { $0 + $1.durationSec } / 60.0
        let swimM = recent.filter { $0.sportType.isSwim }.compactMap(\.distanceMeters).reduce(0, +)

        var items: [(String, String, String, Color)] = []
        if runKm > 0.1 { items.append(("Бег (7 дн.)", String(format: "%.1f км", runKm), "figure.run", .green)) }
        if skiKm > 0.1 { items.append(("Лыжи (7 дн.)", String(format: "%.1f км", skiKm), "figure.skiing.crosscountry", .cyan)) }
        if strengthMin >= 5 { items.append(("Силовые (7 дн.)", String(format: "%.0f мин", strengthMin), "dumbbell.fill", .orange)) }
        if swimM >= 50 { items.append(("Плавание (7 дн.)", String(format: "%.0f м", swimM), "figure.pool.swim", .blue)) }
        if items.isEmpty {
            items.append(("Активность (7 дн.)", "\(recent.count) трен.", "figure.mixed.cardio", .secondary))
        }
        return items
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 1. Главная карточка: Совет на сегодня + факторы восстановления
                DailyRecommendationCard(recommendation: store.dailyRecommendation)

                // 2. Основные показатели
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "Восстановление",
                        value: latestPerf?.recoveryScore.map { String(format: "%.0f / 100", $0) } ?? "–",
                        subtitle: latestPerf?.readinessScore.map { String(format: "Готовность: %.0f", $0) },
                        helpText: "Оценка восстановления по твоей 30-дневной норме сна, пульса покоя и вариабельности пульса (не медицинский показатель).",
                        systemImage: "heart.circle.fill",
                        tint: .green
                    )
                    MetricCard(
                        title: "База (6 нед.)",
                        value: latestPerf.map { String(format: "%.1f", $0.ctl) } ?? "–",
                        subtitle: latestPerf.map { String(format: "Баланс: %+.1f", $0.tsb) },
                        helpText: "Привычная нагрузка за 6 недель (CTL) и текущий баланс свежести (TSB). Ходьба не накручивает нагрузку.",
                        systemImage: "chart.line.uptrend.xyaxis",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Вариабельность",
                        value: latestBio?.hrvSDNNMs.map { String(format: "%.0f мс", $0) } ?? "–",
                        subtitle: latestBio?.restingHeartRateBpm.map { String(format: "Пульс покоя: %.0f", $0) },
                        helpText: "Вариабельность пульса (HRV SDNN, ночная медиана). Чем выше твоей нормы, тем лучше восстановление.",
                        systemImage: "waveform.path.ecg",
                        tint: .purple
                    )
                    MetricCard(
                        title: "Сон",
                        value: latestBio?.sleepTotalMinutes.map { String(format: "%.1f ч", $0 / 60.0) } ?? "–",
                        subtitle: latestBio?.vo2Max.map { String(format: "VO2 Max: %.1f", $0) },
                        helpText: "Общая длительность сна за последнюю ночь без дублирования источников.",
                        systemImage: "bed.double.fill",
                        tint: .indigo
                    )
                }

                // 3. Раздельный объём за 7 дней по видам спорта
                SectionCard(title: "Объём за 7 дней", subtitle: "Раздельно по видам спорта (без бытовой ходьбы)") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                        ForEach(last7DaysBySport, id: \.title) { item in
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.headline)
                                    .foregroundStyle(item.tint)
                                    .frame(width: 28, height: 28)
                                    .background(item.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(item.value)
                                        .font(.subheadline.weight(.bold))
                                        .monospacedDigit()
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }

                // 4. Недельные зоны 80/20 + RPE vs TRIMP
                if store.weeklyZones7d.hasData {
                    WeeklyZoneBalanceCard(distribution: store.weeklyZones7d, compact: true)
                }

                // 5. Быстрый доступ ко всем разделам (особенно удобно на iPhone)
                #if os(iOS)
                SectionCard(title: "Разделы аналитики", subtitle: nil) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        quickNavTile("Нагрузка", subtitle: "ATL / CTL / Зоны", icon: "flame.fill", tint: .orange) {
                            TrainingLoadView(store: store)
                        }
                        quickNavTile("Восстановление", subtitle: "HRV / RHR / Сон", icon: "heart.circle.fill", tint: .green) {
                            RecoveryView(store: store)
                        }
                        quickNavTile("Прогресс", subtitle: "По месяцам и годам", icon: "chart.line.uptrend.xyaxis", tint: .blue) {
                            LongTermProgressView(store: store)
                        }
                        quickNavTile("Плавание", subtitle: "SWOLF и темп", icon: "figure.pool.swim", tint: .cyan) {
                            SwimAnalyticsView(store: store)
                        }
                        quickNavTile("Сравнение", subtitle: "Период к периоду", icon: "arrow.left.arrow.right", tint: .indigo) {
                            ComparisonsView(store: store)
                        }
                        quickNavTile("AI-аналитика", subtitle: "Отчёт и MCP", icon: "sparkles", tint: .purple) {
                            AIBridgeView(store: store)
                        }
                    }
                }
                #endif

                // 6. График Форма / Усталость за 30 дней
                if !store.dailyPerformance.isEmpty {
                    SectionCard(title: "Динамика формы и усталости", subtitle: "CTL (форма 42 дн.) и ATL (усталость 7 дн.)") {
                        Chart {
                            ForEach(store.dailyPerformance.suffix(30)) { day in
                                LineMark(
                                    x: .value("Дата", day.dateKey),
                                    y: .value("CTL", day.ctl),
                                    series: .value("Метрика", "Форма (CTL)")
                                )
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 2.5))

                                LineMark(
                                    x: .value("Дата", day.dateKey),
                                    y: .value("ATL", day.atl),
                                    series: .value("Метрика", "Усталость (ATL)")
                                )
                                .foregroundStyle(.orange)
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 185)
                    }
                }

                // 7. Последние тренировки
                SectionCard(title: "Последние тренировки", subtitle: "Нажми, чтобы открыть подробный разбор") {
                    if store.workouts.isEmpty {
                        ContentUnavailableView(
                            "Нет тренировок",
                            systemImage: "figure.skiing.crosscountry",
                            description: Text("Импортируй данные из Apple Health на iPhone или загрузи демо-данные в Настройках.")
                        )
                    } else {
                        VStack(spacing: 10) {
                            ForEach(store.workouts.prefix(6)) { workout in
                                NavigationLink {
                                    WorkoutDetailView(workout: workout, store: store)
                                } label: {
                                    WorkoutRowView(workout: workout)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        #if os(iOS)
        .refreshable {
            await store.autoSyncHealthKitIfConnected(showToastIfEmpty: true)
        }
        #endif
        .navigationTitle("PulseLab")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.copyToClipboard(store.buildRecentPeriodAIReport(days: 14))
                } label: {
                    Label("Отчёт для AI", systemImage: "sparkles")
                }
            }
        }
    }

    private func quickNavTile<Dest: View>(
        _ title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        @ViewBuilder destination: () -> Dest
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Reusable Daily Recommendation Card

public struct DailyRecommendationCard: View {
    let recommendation: DailyTrainingRecommendation

    private var accent: Color {
        switch recommendation.level {
        case .rest: return .orange
        case .easy: return .blue
        case .moderate: return .teal
        case .push: return .green
        }
    }

    private var symbol: String {
        switch recommendation.level {
        case .rest: return "moon.zzz.fill"
        case .easy: return "figure.walk.motion"
        case .moderate: return "figure.run"
        case .push: return "bolt.fill"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Совет на сегодня")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(recommendation.headline)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
                Spacer()
            }

            if !recommendation.suggestedSession.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(recommendation.suggestedSession)
                        .font(.subheadline)
                    Text("Ориентир пульса: \(recommendation.targetHRBand)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }

            if !recommendation.drivers.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], spacing: 8) {
                    ForEach(recommendation.drivers) { d in
                        let c: Color = d.tone == .good ? .green : (d.tone == .warn ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(d.value)
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(c)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(c.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            if !recommendation.note.isEmpty {
                Text(recommendation.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(accent.opacity(0.25), lineWidth: 1)
        )
    }
}

// MARK: - Reusable Weekly HR Zone Balance (80/20) Card

public struct WeeklyZoneBalanceCard: View {
    let distribution: WeeklyZoneDistribution
    var compact: Bool = false

    private let zoneMeta: [(name: String, color: Color)] = [
        ("Z1", .gray),
        ("Z2", .blue),
        ("Z3", .green),
        ("Z4", .orange),
        ("Z5", .red)
    ]

    public var body: some View {
        SectionCard(
            title: "Пульсовые зоны (\(distribution.days) дн.)",
            subtitle: "\(distribution.statusTitle) • \(Int(distribution.hrCoveragePercent.rounded()))% с пульсом"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                // Полоса 80/20 (Лёгкие Z1–Z2 / Средняя Z3 / Тяжёлые Z4–Z5)
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        let eW = max(0, geo.size.width * (distribution.easyPercent / 100.0))
                        let mW = max(0, geo.size.width * (distribution.moderatePercent / 100.0))
                        let hW = max(0, geo.size.width * (distribution.hardPercent / 100.0))
                        if eW > 1 { RoundedRectangle(cornerRadius: 4).fill(Color.blue.gradient).frame(width: eW) }
                        if mW > 1 { RoundedRectangle(cornerRadius: 4).fill(Color.green.gradient).frame(width: mW) }
                        if hW > 1 { RoundedRectangle(cornerRadius: 4).fill(Color.orange.gradient).frame(width: hW) }
                    }
                }
                .frame(height: 14)

                HStack(spacing: 12) {
                    legendDot(.blue, String(format: "Z1–Z2: %.0f%%", distribution.easyPercent))
                    legendDot(.green, String(format: "Z3: %.0f%%", distribution.moderatePercent))
                    legendDot(.orange, String(format: "Z4–Z5: %.0f%%", distribution.hardPercent))
                    Spacer()
                }
                .font(.caption.weight(.medium))

                if !compact {
                    VStack(spacing: 6) {
                        let maxSec = max(1.0, distribution.zoneSeconds.max() ?? 1.0)
                        ForEach(0..<5, id: \.self) { idx in
                            let sec = distribution.zoneSeconds[idx]
                            let pct = distribution.totalSeconds > 0 ? (sec / distribution.totalSeconds) * 100.0 : 0
                            HStack(spacing: 8) {
                                Text(zoneMeta[idx].name)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(zoneMeta[idx].color)
                                    .frame(width: 24, alignment: .leading)
                                GeometryReader { g in
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(zoneMeta[idx].color.gradient)
                                        .frame(width: max(4, g.size.width * (sec / maxSec)))
                                }
                                .frame(height: 10)
                                Text(String(format: "%.0f мин (%.0f%%)", sec / 60.0, pct))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 86, alignment: .trailing)
                            }
                        }
                    }
                }

                if !distribution.advice.isEmpty {
                    Text(distribution.advice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).monospacedDigit()
        }
    }
}

public struct WorkoutRowView: View {
    let workout: Workout

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    public var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(workout.sportType.tintColor.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: workout.sportType.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(workout.sportType.tintColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(workout.sportType.displayName)
                    .font(.headline)
                Text(Self.dateFormatter.string(from: workout.startDate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    if let dist = workout.distanceMeters, dist > 0 {
                        Text(String(format: "%.2f км", dist / 1000.0))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                    }
                    if let speedLabel = quickSpeedOrPace {
                        Text(speedLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(workout.sportType.tintColor)
                            .monospacedDigit()
                    }
                }
                HStack(spacing: 8) {
                    Text(WorkoutExporters.formatDuration(workout.durationSec))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if let gain = workout.elevationGainMeters, gain >= 15 {
                        Text(String(format: "+%.0fм", gain))
                            .font(.caption)
                            .foregroundStyle(.teal)
                            .monospacedDigit()
                    }
                    if let hr = workout.avgHeartRate {
                        Text(String(format: "%.0f уд", hr))
                            .font(.caption)
                            .foregroundStyle(.red)
                            .monospacedDigit()
                    }
                    if let rpe = workout.rpe {
                        Text("RPE \(rpe)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var quickSpeedOrPace: String? {
        guard let dist = workout.distanceMeters, dist >= 300 else { return nil }
        let dur = workout.movingDurationSec ?? workout.durationSec
        guard dur >= 60 else { return nil }
        if workout.sportType == .running {
            let secPerKm = Int(((dur / dist) * 1000.0).rounded())
            return String(format: "%d:%02d/км", secPerKm / 60, secPerKm % 60)
        }
        if workout.sportType.isSki || workout.sportType == .cycling {
            return String(format: "%.1f км/ч", (dist / dur) * 3.6)
        }
        return nil
    }
}
