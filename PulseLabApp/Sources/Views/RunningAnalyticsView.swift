import SwiftUI
import Charts
import PulseLabCore

public struct RunningAnalyticsView: View {
    let store: PulseLabStore

    private var summary: RunningAnalyticsSummary { store.runningAnalytics }
    private var recentRuns: [Workout] {
        store.workouts.filter { !$0.isDeleted && $0.sportType == .running }
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if summary.totalRuns == 0 {
                    ContentUnavailableView(
                        "Нет пробежек",
                        systemImage: "figure.run",
                        description: Text("Импортируй тренировки из Apple Health на iPhone, чтобы увидеть беговую аналитику.")
                    )
                    .padding(.top, 40)
                } else {
                    // KPI за 30 дней
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 12)], spacing: 12) {
                        MetricCard(
                            title: "Объём (30 дн.)",
                            value: String(format: "%.1f км", summary.last30DaysKm),
                            subtitle: "\(summary.last30DaysRuns) пробежек • всего \(summary.totalRuns)",
                            helpText: "Суммарный беговой километраж за последние 30 дней.",
                            systemImage: "figure.run",
                            tint: .green
                        )
                        MetricCard(
                            title: "Средний темп",
                            value: summary.avgPaceSecPerKm30d.map(formatPace) ?? "–",
                            subtitle: summary.avgHeartRate30d.map { String(format: "Пульс: %.0f уд/мин", $0) },
                            helpText: "Средний темп и средний пульс на пробежках за последние 30 дней.",
                            systemImage: "timer",
                            tint: .blue
                        )
                        MetricCard(
                            title: "Эффективность",
                            value: summary.avgEfficiency30d.map { String(format: "%.2f", $0) } ?? "–",
                            subtitle: "м / удар сердца",
                            helpText: "Сколько метров ты пробегаешь за один удар сердца (скорость / пульс). Чем выше при том же рельефе, тем лучше аэробная форма.",
                            systemImage: "bolt.heart.fill",
                            tint: .purple
                        )
                        MetricCard(
                            title: "Тяжесть (RPE)",
                            value: summary.avgRPE30d.map { String(format: "%.1f / 10", $0) } ?? "–",
                            subtitle: "Оценка Apple Watch",
                            helpText: "Средняя субъективная тяжесть пробежек за последние 30 дней по шкале 1–10.",
                            systemImage: "gauge.with.dots.needle.67percent",
                            tint: .orange
                        )
                    }

                    // Биомеханика бега (Apple Watch) + 1-мин восстановление пульса
                    if summary.avgPowerWatts30d != nil || summary.avgGCTMs30d != nil || summary.avgHRR1Min30d != nil {
                        SectionCard(title: "Техника бега и восстановление пульса (30 дн.)", subtitle: "Данные с Apple Watch – сравнивай похожие пробежки между собой") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                                if let p = summary.avgPowerWatts30d {
                                    biomechTile("Мощность", String(format: "%.0f Вт", p), .orange)
                                }
                                if let gct = summary.avgGCTMs30d {
                                    biomechTile("Контакт с землёй", String(format: "%.0f мс", gct), .blue)
                                }
                                if let osc = summary.avgVertOscCm30d {
                                    biomechTile("Колебания", String(format: "%.1f см", osc), .teal)
                                }
                                if let st = summary.avgStrideM30d {
                                    biomechTile("Длина шага", String(format: "%.2f м", st), .green)
                                }
                                if let hrr = summary.avgHRR1Min30d {
                                    biomechTile("Сброс пульса (1м)", String(format: "-%.0f уд/мин", hrr), .purple)
                                }
                            }
                        }
                    }

                    // Недельный километраж за 12 недель
                    if !summary.weeklyVolumes.isEmpty {
                        SectionCard(title: "Километраж по неделям", subtitle: "Последние 12 недель") {
                            Chart(summary.weeklyVolumes) { w in
                                BarMark(
                                    x: .value("Неделя", w.label),
                                    y: .value("Км", w.distanceKm)
                                )
                                .foregroundStyle(.green.gradient)
                                .cornerRadius(4)
                            }
                            .frame(height: 170)
                        }
                    }

                    // Тренд темпа и пульса
                    if summary.trendPoints.count >= 3 {
                        SectionCard(title: "Тренд эффективности (м / удар)", subtitle: "Рост графика = бежишь быстрее при том же пульсе") {
                            Chart(summary.trendPoints.filter { $0.efficiencyIndex != nil }) { pt in
                                if let eff = pt.efficiencyIndex {
                                    LineMark(
                                        x: .value("Дата", pt.date),
                                        y: .value("Эффективность", eff)
                                    )
                                    .foregroundStyle(.purple)
                                    .interpolationMethod(.catmullRom)

                                    PointMark(
                                        x: .value("Дата", pt.date),
                                        y: .value("Эффективность", eff)
                                    )
                                    .foregroundStyle(.purple)
                                    .symbolSize(24)
                                }
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 165)
                        }
                    }

                    // Личные рекорды
                    if !summary.records.isEmpty {
                        SectionCard(title: "Личные ориентиры", subtitle: "Лучшие результаты по всей истории") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                                ForEach(summary.records) { rec in
                                    if let workout = store.workouts.first(where: { $0.id == rec.workoutID }) {
                                        NavigationLink {
                                            WorkoutDetailView(workout: workout, store: store)
                                        } label: {
                                            recordTile(rec)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        recordTile(rec)
                                    }
                                }
                            }
                        }
                    }

                    // Последние пробежки
                    SectionCard(title: "Последние пробежки", subtitle: "Нажми для разбора сплитов и пульсовых зон") {
                        VStack(spacing: 10) {
                            ForEach(recentRuns.prefix(12)) { workout in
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
            await store.autoSyncHealthKitIfConnected(showToastIfEmpty: !store.isGarminConnected)
            await store.autoSyncGarminIfConnected(force: true)
        }
        #endif
        .navigationTitle("Бег")
    }

    private func biomechTile(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func recordTile(_ rec: RunningRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rec.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(rec.value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text(rec.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func formatPace(_ secPerKm: Double) -> String {
        guard secPerKm.isFinite, secPerKm > 0 else { return "–" }
        let m = Int(secPerKm) / 60
        let s = Int(secPerKm) % 60
        return String(format: "%d:%02d /км", m, s)
    }
}
