import SwiftUI
import Charts
import PulseLabCore

public struct TrainingLoadView: View {
    let store: PulseLabStore

    private var latest: DailyPerformance? { store.dailyPerformance.last }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "Форма (CTL)",
                        value: latest.map { String(format: "%.1f", $0.ctl) } ?? "–",
                        subtitle: "Хроническая (42 дн.)",
                        systemImage: "figure.strengthtraining.traditional",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Усталость (ATL)",
                        value: latest.map { String(format: "%.1f", $0.atl) } ?? "–",
                        subtitle: "Острая (7 дн.)",
                        systemImage: "flame.fill",
                        tint: .orange
                    )
                    MetricCard(
                        title: "Свежесть (TSB)",
                        value: latest.map { String(format: "%+.1f", $0.tsb) } ?? "–",
                        subtitle: tsbInterpretation(latest?.tsb),
                        systemImage: "bolt.fill",
                        tint: (latest?.tsb ?? 0) >= 0 ? .green : .red
                    )
                }

                if !store.dailyPerformance.isEmpty {
                    SectionCard(title: "Дневной TRIMP за 30 дней", subtitle: "Тренировочный импульс по модели Банистера") {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            BarMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("TRIMP", day.dailyTrimp)
                            )
                            .foregroundStyle(.blue.gradient)
                            .cornerRadius(4)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 190)
                    }

                    SectionCard(title: "Баланс свежести (TSB = CTL − ATL)", subtitle: "Оптимальная рабочая зона: от −15 до +5") {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            AreaMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("TSB", day.tsb)
                            )
                            .foregroundStyle(day.tsb >= 0 ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))

                            LineMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("TSB", day.tsb)
                            )
                            .foregroundStyle(.primary)

                            RuleMark(y: .value("Ноль", 0))
                                .foregroundStyle(.secondary.opacity(0.5))
                                .lineStyle(StrokeStyle(dash: [4, 4]))
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 180)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Тренировочная нагрузка")
    }

    private func tsbInterpretation(_ tsb: Double?) -> String {
        guard let tsb else { return "Недостаточно данных" }
        if tsb > 10 { return "Свежесть / подводка" }
        if tsb >= -10 { return "Оптимальный баланс" }
        if tsb >= -25 { return "Продуктивная нагрузка" }
        return "Высокая усталость – нужен отдых"
    }
}
