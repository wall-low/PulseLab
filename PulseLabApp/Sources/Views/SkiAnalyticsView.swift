import SwiftUI
import Charts
import PulseLabCore

public struct SkiAnalyticsView: View {
    let store: PulseLabStore

    private var skiWorkouts: [Workout] {
        store.workouts.filter { $0.sportType.isSki }
    }

    private var seiSeries: [(date: Date, sei: Double, condition: SnowCondition?)] {
        skiWorkouts.compactMap { w in
            guard let m = store.skiMetrics(for: w.id), let sei = m.sei else { return nil }
            return (w.startDate, sei, w.snowCondition)
        }.reversed()
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // 1. Прогноз скольжения на сегодня (Саратов / Маркс / GPS -> Open-Meteo)
                SectionCard(
                    title: "Скольжение сегодня – \(store.forecastLocationTitle)",
                    subtitle: nil
                ) {
                    Picker("Локация", selection: Binding(
                        get: { store.profile.preferredWeatherLocation },
                        set: { newLoc in
                            store.profile.preferredWeatherLocation = newLoc
                            try? store.repository.saveAthleteProfile(store.profile)
                            Task { await store.refreshTodayGlideForecast() }
                        }
                    )) {
                        ForEach(SkiWeatherLocation.allCases) { loc in
                            Text(loc.displayName).tag(loc)
                        }
                    }
                    .pickerStyle(.segmented)

                    if let f = store.todayGlideForecast {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center, spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(glideColor(f.rating).opacity(0.16))
                                        .frame(width: 54, height: 54)
                                    Text("\(f.glideScore)")
                                        .font(.system(.title3, design: .rounded).weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(glideColor(f.rating))
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.headline)
                                        .font(.headline)
                                    Text(f.advice)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }

                            HStack(spacing: 14) {
                                weatherPill(icon: "thermometer.snowflake", text: String(format: "%+.1f °C", f.temperatureC))
                                weatherPill(icon: "humidity.fill", text: String(format: "%.0f%%", f.humidityPercent))
                                weatherPill(icon: "wind", text: String(format: "%.1f м/с", f.windSpeedMps))
                                if f.snowfallCm > 0 {
                                    weatherPill(icon: "cloud.snow.fill", text: String(format: "%.1f см", f.snowfallCm))
                                }
                            }
                        }
                    } else {
                        HStack {
                            Text("Нажми «Обновить», чтобы получить прогноз скольжения на трассе по текущим погодным условиям.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                Task { await store.refreshTodayGlideForecast() }
                            } label: {
                                Label(store.isLoadingForecast ? "Загрузка..." : "Обновить", systemImage: "cloud.snow.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isLoadingForecast)
                        }
                    }
                }

                let totalKm = skiWorkouts.compactMap(\.distanceMeters).reduce(0, +) / 1000.0
                let totalGain = skiWorkouts.compactMap(\.elevationGainMeters).reduce(0, +)
                let latestSEI = seiSeries.last?.sei

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "Лыжный объём",
                        value: String(format: "%.1f км", totalKm),
                        subtitle: "\(skiWorkouts.count) тренировок",
                        systemImage: "figure.skiing.crosscountry",
                        tint: .cyan
                    )
                    MetricCard(
                        title: "Суммарный набор",
                        value: String(format: "%.0f м", totalGain),
                        subtitle: "по сглаженному профилю",
                        systemImage: "mountain.2.fill",
                        tint: .teal
                    )
                    MetricCard(
                        title: "Скорость на пульс",
                        value: latestSEI.map { String(format: "%.2f", $0) } ?? "–",
                        subtitle: "Индекс эффективности (SEI)",
                        helpText: "Скорость на лыжах с поправкой на подъёмы, делённая на средний пульс (SEI). Выше – ты едешь быстрее при том же пульсе. Сравнивай в схожую погоду.",
                        systemImage: "gauge.with.dots.needle.67percent",
                        tint: .blue
                    )
                }

                // 2. Персональный анализ: визуальные шкалы скорости по погоде
                let weatherImpact = store.personalWeatherImpact()
                if !weatherImpact.isEmpty {
                    let maxSpd = max(1.0, weatherImpact.map(\.avgSpeedKmh).max() ?? 15.0)
                    SectionCard(title: "Скорость по погоде", subtitle: nil) {
                        VStack(spacing: 10) {
                            ForEach(weatherImpact) { bucket in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(bucket.label)
                                            .font(.caption.weight(.semibold))
                                        Text("(\(bucket.workoutCount))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(String(format: "%.1f км/ч", bucket.avgSpeedKmh))
                                            .font(.caption.weight(.bold))
                                            .monospacedDigit()
                                        if let sei = bucket.avgSEI {
                                            Text(String(format: "SEI %.2f", sei))
                                                .font(.caption2)
                                                .foregroundStyle(.cyan)
                                                .monospacedDigit()
                                        }
                                    }
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.primary.opacity(0.06))
                                            Capsule().fill(Color.cyan.gradient)
                                                .frame(width: max(8, geo.size.width * min(1.0, bucket.avgSpeedKmh / maxSpd)))
                                        }
                                    }
                                    .frame(height: 7)
                                }
                            }
                        }
                    }
                }

                if !seiSeries.isEmpty {
                    SectionCard(
                        title: "Тренд Ski Efficiency Index (SEI)",
                        subtitle: "Выше = выше нормализованная скорость на том же пульсе (с учётом погоды)"
                    ) {
                        Chart(seiSeries, id: \.date) { item in
                            LineMark(
                                x: .value("Дата", item.date),
                                y: .value("SEI", item.sei)
                            )
                            .foregroundStyle(.cyan)
                            .interpolationMethod(.catmullRom)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))

                            PointMark(
                                x: .value("Дата", item.date),
                                y: .value("SEI", item.sei)
                            )
                            .foregroundStyle(.cyan)
                        }
                        .frame(height: 220)
                    }
                }

                SectionCard(title: "Лыжные тренировки", subtitle: "Рельеф, погода, сплиты по км, SEI и аэробный дрейф") {
                    if skiWorkouts.isEmpty {
                        ContentUnavailableView("Нет лыжных тренировок", systemImage: "figure.skiing.crosscountry")
                    } else {
                        VStack(spacing: 10) {
                            ForEach(skiWorkouts) { workout in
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
            await store.autoSyncHealthKitIfConnected(showToastIfEmpty: !store.isGarminConnected)
            await store.autoSyncGarminIfConnected(force: true)
        }
        #endif
        .navigationTitle("Лыжи – Ski Engine")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await store.refreshTodayGlideForecast() }
                } label: {
                    Label("Прогноз", systemImage: "cloud.snow")
                }
                .disabled(store.isLoadingForecast)
            }
        }
    }

    private func glideColor(_ rating: GlideRating) -> Color {
        switch rating {
        case .fast: return .green
        case .good: return .cyan
        case .moderate: return .orange
        case .heavy: return .red
        }
    }

    private func weatherPill(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.cyan)
            Text(text)
                .font(.caption.weight(.medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }
}
