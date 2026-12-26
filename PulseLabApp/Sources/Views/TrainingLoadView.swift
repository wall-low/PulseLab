import SwiftUI
import Charts
import PulseLabCore

public struct TrainingLoadView: View {
    let store: PulseLabStore
    @State private var zoneWindowDays: Int = 7

    private var latest: DailyPerformance? { store.dailyPerformance.last }
    private var latestBio: DailyBiometrics? { store.dailyBiometrics.last }
    private var activeZones: WeeklyZoneDistribution {
        zoneWindowDays == 7 ? store.weeklyZones7d : store.weeklyZones28d
    }

    private var recentWalking7d: (km: Double, hours: Double, count: Int) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        let walks = store.workouts.filter { $0.sportType == .walking && $0.startDate >= cutoff }
        let km = walks.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
        let hrs = walks.reduce(0.0) { $0 + $1.durationSec } / 3600.0
        return (km, hrs, walks.count)
    }

    private var loadBadge: (title: String, color: Color) {
        guard let latest else { return ("Нет данных", .secondary) }
        if store.dailyPerformance.count < 14 || latest.ctl < 10 {
            return ("База накапливается", .blue)
        }
        let ratio = latest.atl / max(1.0, latest.ctl)
        if ratio > 1.45 { return ("Нагрузка выше привычной", .orange) }
        if ratio >= 1.15 { return ("Продуктивный блок", .blue) }
        if ratio >= 0.85 { return ("Оптимальный баланс", .green) }
        return ("Восстановление", .teal)
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Ночные показатели (Vitals Apple Watch: RMSSD/SDNN, RHR, температура запястья, дыхание)
                if let bio = latestBio {
                    SectionCard(
                        title: "Ночные показатели (\(bio.dateKey))",
                        subtitle: bio.usesRMSSD ? "Нативный RMSSD во сне (watchOS 27)" : "Показатели во сне (Apple Watch)"
                    ) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                            vitalTile(bio.usesRMSSD ? "HRV RMSSD" : "HRV SDNN", bio.effectiveHRVMs.map { String(format: "%.0f мс", $0) } ?? "–", .purple)
                            vitalTile("Пульс покоя", bio.restingHeartRateBpm.map { String(format: "%.0f уд/мин", $0) } ?? "–", .red)
                            vitalTile("Сон", bio.sleepTotalMinutes.map { String(format: "%.1f ч", $0 / 60.0) } ?? "–", .indigo)
                            if let t = bio.wristTempDeltaC {
                                vitalTile("Запястье", String(format: "%+.2f °C", t), t >= 0.45 ? .orange : .teal)
                            }
                            if let r = bio.respiratoryRate {
                                vitalTile("Дыхание", String(format: "%.1f /мин", r), .cyan)
                            }
                        }
                    }
                }

                // История расчётной нагрузки (без нормативных диагнозов)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "База (6 нед.)",
                        value: latest.map { String(format: "%.1f", $0.ctl) } ?? "–",
                        subtitle: "CTL (сглаженный TRIMP)",
                        helpText: "Средняя ежедневная нагрузка за последние 6 недель (CTL). Показывает, к какому объёму организм уже привык.",
                        systemImage: "figure.strengthtraining.traditional",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Неделя (7 дн.)",
                        value: latest.map { String(format: "%.1f", $0.atl) } ?? "–",
                        subtitle: latest.map { String(format: "ATL • TSB %+.1f", $0.tsb) } ?? "ATL",
                        helpText: "Средняя нагрузка за последние 7 дней (ATL) и разница с 6-недельной базой (TSB).",
                        systemImage: "flame.fill",
                        tint: .orange
                    )
                }

                // Недельная пирамида пульсовых зон Z1–Z5 + баланс 80/20
                Picker("Период зон", selection: $zoneWindowDays) {
                    Text("7 дней").tag(7)
                    Text("28 дней").tag(28)
                }
                .pickerStyle(.segmented)

                WeeklyZoneBalanceCard(distribution: activeZones, compact: false)

                // Субъективная нагрузка (ручной sRPE) vs TRIMP + монотонность Фостера
                let pLoad = store.perceivedLoad
                if pLoad.workoutCount > 0 || pLoad.estimatedCount > 0 {
                    let tone: Color = pLoad.status == .elevatedFatigue ? .orange : (pLoad.status == .fresh ? .green : .blue)
                    SectionCard(title: "Ручной sRPE vs Пульс", subtitle: pLoad.headline) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                if let avgRPE = pLoad.avgRPE {
                                    Text(String(format: "Ср. RPE: %.1f / 10 • 7д sRPE: %.0f", avgRPE, pLoad.weeklySessionRPE))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(tone)
                                }
                                Spacer()
                                if let mono = pLoad.weeklyMonotony {
                                    Text(String(format: "Монотонность: %.2f", mono))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if pLoad.recentPoints.count >= 2 {
                                Chart(pLoad.recentPoints) { pt in
                                    BarMark(
                                        x: .value("Дата", pt.date, unit: .day),
                                        y: .value("RPE", pt.rpe)
                                    )
                                    .foregroundStyle(pt.rpe >= 7 ? Color.orange.gradient : Color.blue.gradient)
                                    .cornerRadius(4)
                                }
                                .chartYScale(domain: 0...10)
                                .frame(height: 120)
                            }
                            Text(pLoad.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Отдельная компактная карточка для повседневной ходьбы (не влияет на ATL/CTL)
                let walk = recentWalking7d
                if walk.count > 0 {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.gray.opacity(0.15))
                                .frame(width: 38, height: 38)
                            Image(systemName: "figure.walk")
                                .foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Повседневная ходьба (7 дн.)")
                                .font(.subheadline.weight(.semibold))
                            Text("Отдельно от спортивной нагрузки")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.1f км", walk.km))
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                            Text(String(format: "%.1f ч • %d раз", walk.hours, walk.count))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if !store.dailyPerformance.isEmpty {
                    SectionCard(title: "Нагрузка по дням (30 дн.)", subtitle: "Баллы TRIMP") {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            BarMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("Баллы", day.dailyTrimp)
                            )
                            .foregroundStyle(.blue.gradient)
                            .cornerRadius(4)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 170)
                    }

                    SectionCard(title: "База и неделя (30 дн.)", subtitle: "Синяя – 6 нед., оранжевая – 7 дн.") {
                        Chart(store.dailyPerformance.suffix(30)) { day in
                            LineMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("CTL", day.ctl),
                                series: .value("Серия", "База")
                            )
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                            .interpolationMethod(.catmullRom)

                            LineMark(
                                x: .value("Дата", day.dateKey),
                                y: .value("ATL", day.atl),
                                series: .value("Серия", "Неделя")
                            )
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                            .interpolationMethod(.catmullRom)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 160)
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
        .navigationTitle("Форма")
    }

    private func vitalTile(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct TSBGaugeBar: View {
    let tsb: Double

    var body: some View {
        // Диапазон шкалы: от -30 (слева, нагрузка) до +20 (справа, свежесть)
        let clamped = max(-30.0, min(20.0, tsb))
        let normalized = (clamped - (-30.0)) / 50.0 // 0...1
        let zeroPos = 30.0 / 50.0 // 0.6

        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    LinearGradient(
                        colors: [.orange, .blue, .green, .teal],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .opacity(0.28)
                    .clipShape(Capsule())

                    // Метка нуля
                    Rectangle()
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 1.5, height: 14)
                        .offset(x: geo.size.width * zeroPos)

                    // Текущее положение
                    Circle()
                        .fill(Color.primary)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: max(0, min(geo.size.width - 12, geo.size.width * normalized - 6)))
                }
            }
            .frame(height: 14)

            HStack {
                Text("Нагрузка").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("0").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("Свежесть").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
