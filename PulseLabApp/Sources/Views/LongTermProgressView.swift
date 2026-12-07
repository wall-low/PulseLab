import SwiftUI
import Charts
import PulseLabCore

public struct LongTermProgressView: View {
    let store: PulseLabStore
    @State private var selectedSport: SportType = .skiSkate
    @State private var horizon: ProgressHorizon = .oneYear

    private var report: LongTermProgressReport {
        LongTermProgressEngine.buildReport(
            workouts: store.workouts,
            biometrics: store.dailyBiometrics,
            sport: selectedSport,
            horizon: horizon
        )
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Переключатель вида спорта и горизонта
                VStack(spacing: 10) {
                    Picker("Спорт", selection: $selectedSport) {
                        Text("Лыжи").tag(SportType.skiSkate)
                        Text("Бег").tag(SportType.running)
                        Text("Плавание").tag(SportType.swimPool)
                    }
                    .pickerStyle(.segmented)

                    Picker("Период", selection: $horizon) {
                        ForEach(ProgressHorizon.allCases) { h in
                            Text(h.rawValue).tag(h)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // Сводные KPI за выбранный период
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "Объём",
                        value: String(format: "%.0f км", report.totalDistanceKm),
                        subtitle: "\(report.totalWorkouts) трен. • \(String(format: "%.1f ч", report.totalHours))",
                        helpText: "Суммарный километраж и количество тренировок за выбранный период.",
                        systemImage: selectedSport.symbolName,
                        tint: selectedSport.tintColor
                    )
                    MetricCard(
                        title: "Регулярность",
                        value: String(format: "%.1f / нед", report.avgWorkoutsPerWeek),
                        subtitle: report.speedOrPaceChangeText ?? "Среднее число тренировок",
                        helpText: "Сколько тренировок этого вида спорта в среднем приходилось на одну неделю за выбранный период.",
                        systemImage: "calendar.badge.clock",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Рост формы",
                        value: report.efficiencyChangePercent.map { String(format: "%+.1f%%", $0) } ?? "–",
                        subtitle: "Скорость при том же пульсе",
                        helpText: "Сравнение медианной скорости на удар пульса во второй половине периода против первой. Плюс – при том же пульсе ты едешь/бежишь быстрее.",
                        systemImage: "arrow.up.right.circle.fill",
                        tint: (report.efficiencyChangePercent ?? 0) >= 0 ? .green : .orange
                    )
                }

                // Блок: что повлияло на прогресс (инсайты и корреляции)
                if !report.insights.isEmpty {
                    SectionCard(
                        title: "Что изменилось и что могло повлиять",
                        subtitle: "Наблюдаемые связи по твоей истории (объём, сон, пульс покоя)"
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(report.insights) { insight in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: iconName(for: insight.isPositive))
                                        .foregroundStyle(iconColor(for: insight.isPositive))
                                        .font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(insight.title)
                                            .font(.subheadline.weight(.semibold))
                                        Text(insight.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }

                // График эффективности (скорость на пульс) по месяцам
                let effPoints = report.monthlyPoints.filter { $0.medianEfficiency != nil }
                if effPoints.count >= 2 {
                    SectionCard(
                        title: "Эффективность по месяцам",
                        subtitle: "Медиана скорости на 1 удар пульса (выше = лучше аэробная форма)"
                    ) {
                        Chart(effPoints) { pt in
                            if let eff = pt.medianEfficiency {
                                LineMark(
                                    x: .value("Месяц", pt.displayLabel),
                                    y: .value("Эффективность", eff)
                                )
                                .foregroundStyle(selectedSport.tintColor)
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 2.5))

                                PointMark(
                                    x: .value("Месяц", pt.displayLabel),
                                    y: .value("Эффективность", eff)
                                )
                                .foregroundStyle(selectedSport.tintColor)
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 190)
                    }
                }

                // График месячного объёма (км)
                if !report.monthlyPoints.isEmpty {
                    SectionCard(
                        title: "Километраж по месяцам",
                        subtitle: "Видно объём, сезонность и перерывы"
                    ) {
                        Chart(report.monthlyPoints) { pt in
                            BarMark(
                                x: .value("Месяц", pt.displayLabel),
                                y: .value("Км", pt.totalDistanceKm)
                            )
                            .foregroundStyle(selectedSport.tintColor.gradient)
                            .cornerRadius(4)
                        }
                        .frame(height: 180)
                    }
                } else {
                    SectionCard(title: "Пока нет данных за этот период", subtitle: nil) {
                        Text("Зайди в Настройки → «Загрузить историю за годы» (1 год, 3 года или 5 лет), чтобы один раз подгрузить всю твою историю из Apple Здоровья.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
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
        .navigationTitle("Прогресс за годы")
    }

    private func iconName(for positive: Bool?) -> String {
        switch positive {
        case true: return "arrow.up.circle.fill"
        case false: return "exclamationmark.circle.fill"
        case nil: return "equal.circle.fill"
        }
    }

    private func iconColor(for positive: Bool?) -> Color {
        switch positive {
        case true: return .green
        case false: return .orange
        case nil: return .blue
        }
    }
}
