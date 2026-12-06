import SwiftUI
import Charts
import PulseLabCore

public struct SwimAnalyticsView: View {
    let store: PulseLabStore
    @State private var css400Sec: String = "380"
    @State private var css200Sec: String = "180"

    private var swimWorkouts: [Workout] {
        store.workouts.filter { $0.sportType.isSwim }
    }

    private var swolfSeries: [(date: Date, swolf: Double, pace: Double?)] {
        swimWorkouts.compactMap { w in
            guard let m = store.swimMetrics(for: w.id), let swolf = m.avgSwolf else { return nil }
            return (w.startDate, swolf, m.avgPacePer100mSec)
        }.reversed()
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                let totalMeters = swimWorkouts.compactMap(\.distanceMeters).reduce(0, +)
                let latestSwolf = swolfSeries.last?.swolf
                let latestPace = swolfSeries.last?.pace

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    MetricCard(
                        title: "Объём плавания",
                        value: String(format: "%.0f м", totalMeters),
                        subtitle: "\(swimWorkouts.count) тренировок",
                        systemImage: "figure.pool.swim",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Последний SWOLF",
                        value: latestSwolf.map { String(format: "%.1f", $0) } ?? "–",
                        subtitle: "Ниже = эффективнее",
                        systemImage: "water.waves",
                        tint: .indigo
                    )
                    MetricCard(
                        title: "Средний темп",
                        value: latestPace.map { "\(WorkoutExporters.formatPace($0)) /100м" } ?? "–",
                        subtitle: store.profile.cssPacePer100mSec.map { "CSS: \(WorkoutExporters.formatPace($0)) /100м" },
                        systemImage: "stopwatch.fill",
                        tint: .teal
                    )
                }

                if !swolfSeries.isEmpty {
                    SectionCard(title: "Тренд SWOLF", subtitle: "Время бассейна (сек) + количество гребков") {
                        Chart(swolfSeries, id: \.date) { item in
                            LineMark(
                                x: .value("Дата", item.date),
                                y: .value("SWOLF", item.swolf)
                            )
                            .foregroundStyle(.blue)
                            .interpolationMethod(.catmullRom)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))

                            PointMark(
                                x: .value("Дата", item.date),
                                y: .value("SWOLF", item.swolf)
                            )
                            .foregroundStyle(.blue)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 210)
                    }
                }

                SectionCard(title: "Калькулятор CSS (Critical Swim Speed)", subtitle: "По тесту 400 м и 200 м (в секундах)") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading) {
                            Text("400 м (сек)").font(.caption).foregroundStyle(.secondary)
                            TextField("380", text: $css400Sec)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading) {
                            Text("200 м (сек)").font(.caption).foregroundStyle(.secondary)
                            TextField("180", text: $css200Sec)
                                .textFieldStyle(.roundedBorder)
                        }
                        if let t400 = Double(css400Sec), let t200 = Double(css200Sec),
                           let css = SwimEngine.calculateCSSPacePer100m(time400Sec: t400, time200Sec: t200) {
                            VStack(alignment: .leading) {
                                Text("Темп CSS").font(.caption).foregroundStyle(.secondary)
                                Text("\(WorkoutExporters.formatPace(css)) /100м")
                                    .font(.headline)
                                    .monospacedDigit()
                            }
                            Button("Сохранить") {
                                store.profile.cssPacePer100mSec = css
                                store.saveProfile()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }

                SectionCard(title: "Тренировки по плаванию", subtitle: "Отрезки, стили, темп и усталость техники") {
                    if swimWorkouts.isEmpty {
                        ContentUnavailableView("Нет тренировок по плаванию", systemImage: "figure.pool.swim")
                    } else {
                        VStack(spacing: 10) {
                            ForEach(swimWorkouts) { workout in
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
        .navigationTitle("Плавание – Swim Engine")
    }
}
