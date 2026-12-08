import SwiftUI
import Charts
import PulseLabCore

public struct RecoveryView: View {
    let store: PulseLabStore

    private var latestBio: DailyBiometrics? { store.dailyBiometrics.last }
    private var latestPerf: DailyPerformance? { store.dailyPerformance.last }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DailyRecommendationCard(recommendation: store.dailyRecommendation)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "Восстановление",
                        value: latestPerf?.recoveryScore.map { String(format: "%.0f / 100", $0) } ?? "–",
                        subtitle: "Оценка по твоей 30-дн. норме",
                        helpText: "Считается по отклонению ночной вариабельности пульса, пульса покоя, сна и нагрузки от твоей 30-дневной базы (не медицинский показатель).",
                        systemImage: "battery.100percent",
                        tint: .green
                    )
                    MetricCard(
                        title: "Вариабельность",
                        value: latestBio?.hrvSDNNMs.map { String(format: "%.0f мс", $0) } ?? "–",
                        subtitle: "Ночная медиана (HRV)",
                        helpText: "Вариабельность пульса (HRV SDNN) по ночным/утренним замерам. Чем выше твоей обычной нормы, тем лучше восстановление.",
                        systemImage: "waveform.path.ecg",
                        tint: .purple
                    )
                    MetricCard(
                        title: "Пульс покоя",
                        value: latestBio?.restingHeartRateBpm.map { String(format: "%.0f уд/мин", $0) } ?? "–",
                        subtitle: "Ниже нормы = лучше",
                        helpText: "Средний пульс в состоянии покоя. Заметный рост на 4–6 уд/мин выше твоей нормы часто сигнализирует об усталости или простуде.",
                        systemImage: "heart.fill",
                        tint: .red
                    )
                    MetricCard(
                        title: "Сон",
                        value: latestBio?.sleepTotalMinutes.map { String(format: "%.1f ч", $0 / 60.0) } ?? "–",
                        subtitle: latestBio?.vo2Max.map { String(format: "VO2 Max: %.1f", $0) },
                        helpText: "Общая длительность сна за ночь (перекрывающиеся записи Apple Watch и iPhone объединяются без удвоения).",
                        systemImage: "bed.double.fill",
                        tint: .indigo
                    )
                }

                if !store.dailyBiometrics.isEmpty {
                    SectionCard(title: "HRV (SDNN, мс) за 30 дней", subtitle: "Отклонение от личного 30-дневного коридора") {
                        Chart(store.dailyBiometrics.suffix(30)) { day in
                            if let hrv = day.hrvSDNNMs {
                                AreaMark(
                                    x: .value("Дата", day.dateKey),
                                    y: .value("HRV", hrv)
                                )
                                .foregroundStyle(.purple.opacity(0.15))
                                .interpolationMethod(.catmullRom)

                                LineMark(
                                    x: .value("Дата", day.dateKey),
                                    y: .value("HRV", hrv)
                                )
                                .foregroundStyle(.purple)
                                .interpolationMethod(.catmullRom)
                            }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 190)
                    }

                    SectionCard(title: "Пульс покоя (уд/мин) за 30 дней", subtitle: "Резкий рост часто сигнализирует о недовосстановлении") {
                        Chart(store.dailyBiometrics.suffix(30)) { day in
                            if let rhr = day.restingHeartRateBpm {
                                LineMark(
                                    x: .value("Дата", day.dateKey),
                                    y: .value("RHR", rhr)
                                )
                                .foregroundStyle(.red)
                                .interpolationMethod(.catmullRom)
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXAxis(.hidden)
                        .frame(height: 170)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Восстановление")
    }
}
