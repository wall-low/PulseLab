import SwiftUI
import PulseLabCore

public struct ComparisonsView: View {
    let store: PulseLabStore
    @State private var periodDays: Int = 14
    @State private var sportFilter: SportType? = nil

    private var comparison: PeriodComparison? {
        let now = Date()
        guard let mid = Calendar.current.date(byAdding: .day, value: -periodDays, to: now),
              let start = Calendar.current.date(byAdding: .day, value: -periodDays * 2, to: now) else {
            return nil
        }
        return try? AnalysisOrchestrator.comparePeriods(
            repository: store.repository,
            sport: sportFilter,
            labelA: "Предыдущие \(periodDays) дн.",
            rangeA: start...mid,
            labelB: "Последние \(periodDays) дн.",
            rangeB: mid...now
        )
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack {
                    Picker("Период", selection: $periodDays) {
                        Text("7 дней").tag(7)
                        Text("14 дней").tag(14)
                        Text("30 дней").tag(30)
                    }
                    .pickerStyle(.segmented)

                    Picker("Спорт", selection: $sportFilter) {
                        Text("Все виды").tag(SportType?.none)
                        Text("Лыжи (конёк)").tag(SportType?.some(.skiSkate))
                        Text("Плавание").tag(SportType?.some(.swimPool))
                        Text("Бег").tag(SportType?.some(.running))
                    }
                }

                if let cmp = comparison {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                        deltaCard("Дистанция",
                                  a: String(format: "%.1f км", cmp.periodA.totalDistanceMeters / 1000.0),
                                  b: String(format: "%.1f км", cmp.periodB.totalDistanceMeters / 1000.0),
                                  delta: cmp.distanceDeltaPercent)
                        deltaCard("Нагрузка TRIMP",
                                  a: String(format: "%.0f", cmp.periodA.totalTrimp),
                                  b: String(format: "%.0f", cmp.periodB.totalTrimp),
                                  delta: cmp.trimpDeltaPercent)
                        if cmp.periodA.avgSkiSEI != nil || cmp.periodB.avgSkiSEI != nil {
                            deltaCard("Средний SEI (лыжи)",
                                      a: cmp.periodA.avgSkiSEI.map { String(format: "%.2f", $0) } ?? "–",
                                      b: cmp.periodB.avgSkiSEI.map { String(format: "%.2f", $0) } ?? "–",
                                      delta: cmp.seiDeltaPercent)
                        }
                        if cmp.periodA.avgSwimSwolf != nil || cmp.periodB.avgSwimSwolf != nil {
                            deltaCard("Средний SWOLF",
                                      a: cmp.periodA.avgSwimSwolf.map { String(format: "%.1f", $0) } ?? "–",
                                      b: cmp.periodB.avgSwimSwolf.map { String(format: "%.1f", $0) } ?? "–",
                                      delta: cmp.swolfDeltaPercent)
                        }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Сравнение периодов")
    }

    private func deltaCard(_ title: String, a: String, b: String, delta: Double?) -> some View {
        SectionCard(title: title, subtitle: nil) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Было").font(.caption).foregroundStyle(.secondary)
                    Text(a).font(.headline).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Стало").font(.caption).foregroundStyle(.secondary)
                    Text(b).font(.headline).monospacedDigit()
                }
            }
            if let delta {
                Text(String(format: "%+.1f%%", delta))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(delta >= 0 ? .green : .orange)
            }
        }
    }
}
