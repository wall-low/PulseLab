import SwiftUI
import Charts
import PulseLabCore

public struct DashboardView: View {
    let store: PulseLabStore

    private var latestPerf: DailyPerformance? { store.dailyPerformance.last }
    private var latestBio: DailyBiometrics? { store.dailyBiometrics.last }
    private var recent7DaysDistanceKm: Double {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return store.workouts
            .filter { $0.startDate >= cutoff && $0.effectiveIncludeInTrainingLoad }
            .compactMap(\.distanceMeters)
            .reduce(0, +) / 1000.0
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Верхний ряд KPI
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "Восстановление",
                        value: latestPerf?.recoveryScore.map { String(format: "%.0f / 100", $0) } ?? "–",
                        subtitle: latestPerf?.readinessScore.map { String(format: "Готовность: %.0f", $0) },
                        helpText: "Оценка восстановления по твоей 30-дневной норме сна, пульса покоя и вариабельности пульса (не медицинский показатель).",
                        systemImage: "heart.circle.fill",
                        tint: .green
                    )
                    MetricCard(
                        title: "База (6 недель)",
                        value: latestPerf.map { String(format: "%.1f", $0.ctl) } ?? "–",
                        subtitle: latestPerf.map { String(format: "Баланс: %+.1f (CTL/TSB)", $0.tsb) },
                        helpText: "Привычная нагрузка за 6 недель (CTL) и текущий баланс относительно прошлой недели (TSB). Ходьба не накручивает нагрузку.",
                        systemImage: "chart.line.uptrend.xyaxis",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Вариабельность",
                        value: latestBio?.hrvSDNNMs.map { String(format: "%.0f мс", $0) } ?? "–",
                        subtitle: latestBio?.restingHeartRateBpm.map { String(format: "Пульс покоя: %.0f", $0) },
                        helpText: "Вариабельность пульса (HRV SDNN, ночная медиана). Чем выше относительно твоей обычной нормы, тем лучше восстановление.",
                        systemImage: "waveform.path.ecg",
                        tint: .purple
                    )
                    MetricCard(
                        title: "Объём за 7 дн.",
                        value: String(format: "%.1f км", recent7DaysDistanceKm),
                        subtitle: "\(store.workouts.count) записей в базе",
                        helpText: "Суммарная дистанция тренировок за последние 7 дней (без повседневной ходьбы).",
                        systemImage: "figure.skiing.crosscountry",
                        tint: .cyan
                    )
                }

                // График Форма / Усталость за 30 дней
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
                        .frame(height: 200)
                    }
                }

                // Последние тренировки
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
            .padding(20)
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
