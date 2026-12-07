import SwiftUI
import Charts
import PulseLabCore

public struct TrainingLoadView: View {
    let store: PulseLabStore

    private var latest: DailyPerformance? { store.dailyPerformance.last }

    private var loadAssessment: (title: String, detail: String, color: Color) {
        guard let latest else {
            return ("Нет данных", "Загрузи тренировки из Apple Здоровья, чтобы увидеть нагрузку.", .secondary)
        }
        let historyDays = store.dailyPerformance.count
        if historyDays < 14 || latest.ctl < 10 {
            return (
                "База ещё накапливается",
                "Для точного сравнения нужна история минимум 2–3 недели регулярных тренировок. Обычная ходьба в расчёт не входит.",
                .blue
            )
        }
        let ratio = latest.atl / max(1.0, latest.ctl)
        if ratio > 1.45 {
            return (
                "Нагрузка заметно выше привычной",
                "За последнюю неделю объём и интенсивность сильно выросли относительно твоей 6-недельной базы – проверь самочувствие и сон.",
                .orange
            )
        }
        if ratio >= 1.15 {
            return (
                "Продуктивная нагрузка",
                "Недельная нагрузка чуть выше обычной базы – хороший рабочий блок для роста выносливости.",
                .blue
            )
        }
        if ratio >= 0.85 {
            return (
                "Комфортный баланс",
                "Нагрузка за неделю совпадает с твоей привычной базой. Подходит для стабильных тренировок.",
                .green
            )
        }
        return (
            "Восстановление / подводка",
            "Нагрузка за неделю ниже привычной базы – организм восстанавливается и набирает свежесть.",
            .teal
        )
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Понятная карточка статуса
                let status = loadAssessment
                SectionCard(title: status.title, subtitle: "Ходьба по умолчанию не учитывается в нагрузке") {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "figure.run.circle.fill")
                            .font(.title)
                            .foregroundStyle(status.color)
                        Text(status.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "База (6 недель)",
                        value: latest.map { String(format: "%.1f", $0.ctl) } ?? "–",
                        subtitle: "Долгосрочная нагрузка (CTL)",
                        helpText: "Средняя ежедневная нагрузка за последние 6 недель (CTL). Показывает, к какому объёму организм уже привык.",
                        systemImage: "figure.strengthtraining.traditional",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Нагрузка (7 дней)",
                        value: latest.map { String(format: "%.1f", $0.atl) } ?? "–",
                        subtitle: "Недавние тренировки (ATL)",
                        helpText: "Средняя нагрузка за последнюю неделю (ATL). Быстро растёт после тяжёлых пробежек или лыж.",
                        systemImage: "flame.fill",
                        tint: .orange
                    )
                    MetricCard(
                        title: "Баланс нагрузки",
                        value: latest.map { String(format: "%+.1f", $0.tsb) } ?? "–",
                        subtitle: "База минус неделя (TSB)",
                        helpText: "Разница между 6-недельной базой и прошлой неделей (TSB). Ниже нуля – нагрузка выше привычной, выше нуля – ты свежий.",
                        systemImage: "scale.3d",
                        tint: status.color
                    )
                }

                if !store.dailyPerformance.isEmpty {
                    SectionCard(
                        title: "Баллы нагрузки по дням (30 дн.)",
                        subtitle: "Считаются по времени и пульсу тренировок (TRIMP). Ходьба исключена по умолчанию"
                    ) {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            BarMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("Баллы", day.dailyTrimp)
                            )
                            .foregroundStyle(.blue.gradient)
                            .cornerRadius(4)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 190)
                    }

                    SectionCard(
                        title: "Баланс нагрузки (30 дн.)",
                        subtitle: "Выше 0 – свежесть, ниже 0 – активный тренировочный блок"
                    ) {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            AreaMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("Баланс", day.tsb)
                            )
                            .foregroundStyle(day.tsb >= 0 ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))

                            LineMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("Баланс", day.tsb)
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
        #if os(iOS)
        .refreshable {
            await store.autoSyncHealthKitIfConnected(showToastIfEmpty: true)
        }
        #endif
        .navigationTitle("Нагрузка")
    }
}
