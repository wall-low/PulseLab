import SwiftUI
import Charts
import PulseLabCore

public struct WorkoutDetailView: View {
    @State private var workout: Workout
    let store: PulseLabStore

    public init(workout: Workout, store: PulseLabStore) {
        self._workout = State(initialValue: workout)
        self.store = store
    }

    public var body: some View {
        let skiMetrics = store.skiMetrics(for: workout.id)
        let segments = store.segments(for: workout.id)
        let swimMetrics = store.swimMetrics(for: workout.id)
        let swimLaps = store.swimLaps(for: workout.id)
        let track = store.track(for: workout.id)

        ScrollView {
            VStack(spacing: 20) {
                // Основные KPI
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "Дистанция",
                        value: workout.distanceMeters.map { String(format: "%.2f км", $0 / 1000.0) } ?? "–",
                        subtitle: workout.elevationGainMeters.map { String(format: "Набор: %.0f м", $0) },
                        systemImage: workout.sportType.symbolName,
                        tint: workout.sportType.tintColor
                    )
                    MetricCard(
                        title: "Время",
                        value: WorkoutExporters.formatDuration(workout.durationSec),
                        subtitle: workout.movingDurationSec.map { "В движении: \(WorkoutExporters.formatDuration($0))" },
                        systemImage: "clock.fill",
                        tint: .blue
                    )
                    MetricCard(
                        title: "Пульс",
                        value: workout.avgHeartRate.map { String(format: "%.0f уд/мин", $0) } ?? "–",
                        subtitle: workout.maxHeartRate.map { String(format: "Макс: %.0f", $0) },
                        systemImage: "heart.fill",
                        tint: .red
                    )
                    MetricCard(
                        title: "Баллы нагрузки",
                        value: workout.effectiveIncludeInTrainingLoad
                            ? (workout.trimp.map { String(format: "%.0f", $0) } ?? "–")
                            : "Не учтена",
                        subtitle: workout.effectiveIncludeInTrainingLoad ? "TRIMP • \(workout.sourceApp)" : "Ходьба исключена из нагрузки",
                        helpText: "Баллы нагрузки (TRIMP) по времени и пульсу. Обычная ходьба по умолчанию не идёт в усталость, но ниже её можно включить вручную.",
                        systemImage: "flame.fill",
                        tint: workout.effectiveIncludeInTrainingLoad ? .orange : .gray
                    )
                }

                // Переключатель учёта в нагрузке (особенно полезно для ходьбы / прогулок)
                SectionCard(title: "Учёт в тренировочной нагрузке", subtitle: "Обычные прогулки и ходьба по умолчанию не влияют на усталость и баланс") {
                    Toggle("Учитывать эту тренировку в нагрузке", isOn: Binding(
                        get: { workout.effectiveIncludeInTrainingLoad },
                        set: { newVal in
                            workout.includeInTrainingLoad = newVal
                            store.updateWorkoutMetadata(workout)
                        }
                    ))
                }

                #if os(iOS)
                if (track?.gpsPoints.isEmpty ?? true) && (workout.sportType.isSki || workout.sportType == .running || workout.sportType == .cycling) {
                    SectionCard(
                        title: "Детальный GPS и пульс",
                        subtitle: "Для архивных тренировок маршрут загружается по нажатию, чтобы не тормозить импорт за годы"
                    ) {
                        Button {
                            Task { await store.loadDetailedTrackFromHealthKit(workoutID: workout.id) }
                        } label: {
                            Label(store.isBusy ? "Загрузка..." : "Загрузить GPS и пульс из Apple Здоровья", systemImage: "map.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)
                    }
                }
                #endif

                // Лыжный разбор
                if let ski = skiMetrics {
                    SectionCard(title: "Ski Engine – эффективность и рельеф", subtitle: "Алгоритм \(ski.calcVersion)") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                            miniStat("Ср. скорость", String(format: "%.1f км/ч", ski.avgSpeedMps * 3.6))
                            miniStat("Grade-Adj Speed", String(format: "%.1f км/ч", ski.gradeAdjustedSpeedMps * 3.6))
                            miniStat("SEI", ski.sei.map { String(format: "%.2f", $0) } ?? "–")
                            miniStat("Подъёмы", ski.climbAvgSpeedMps.map { String(format: "%.1f км/ч", $0 * 3.6) } ?? "–")
                            miniStat("Равнина", ski.flatAvgSpeedMps.map { String(format: "%.1f км/ч", $0 * 3.6) } ?? "–")
                            miniStat("Аэроб. дрейф", ski.cardiovascularDriftPercent.map { String(format: "%+.1f%%", $0) } ?? "–")
                        }

                        if !segments.isEmpty {
                            Divider()
                            Text("Участки рельефа (\(segments.count))")
                                .font(.subheadline.weight(.semibold))
                            ForEach(segments.prefix(8)) { seg in
                                HStack {
                                    Text(seg.terrainType.displayName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(seg.terrainType == .climb ? .orange : (seg.terrainType == .descent ? .green : .secondary))
                                        .frame(width: 70, alignment: .leading)
                                    Text(String(format: "%.0f м (%+.1f%%)", seg.distanceMeters, seg.avgGradePercent))
                                        .font(.caption)
                                        .monospacedDigit()
                                    Spacer()
                                    Text(String(format: "%.1f км/ч", seg.avgSpeedMps * 3.6))
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                    if let hr = seg.avgHeartRate {
                                        Text(String(format: "%.0f уд", hr))
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                            .frame(width: 48, alignment: .trailing)
                                    }
                                }
                            }
                        }

                        if !ski.splits.isEmpty {
                            Divider()
                            Text("Сплиты по километрам")
                                .font(.subheadline.weight(.semibold))
                            ForEach(ski.splits, id: \.kilometerIndex) { split in
                                HStack {
                                    Text("\(split.kilometerIndex) км")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 44, alignment: .leading)
                                    Text(String(format: "%.1f км/ч", split.avgSpeedMps * 3.6))
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                    Spacer()
                                    Text(String(format: "+%.0f м", split.elevationGainMeters))
                                        .font(.caption)
                                        .foregroundStyle(.teal)
                                        .frame(width: 48, alignment: .trailing)
                                    if let hr = split.avgHeartRate {
                                        Text(String(format: "%.0f уд", hr))
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                            .frame(width: 48, alignment: .trailing)
                                    }
                                    if let sei = split.sei {
                                        Text(String(format: "SEI %.2f", sei))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 60, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }

                    if let motionJSON = track?.motionSummaryJSON,
                       let motionData = motionJSON.data(using: .utf8),
                       let motion = try? JSONDecoder().decode(SkiMotionSummary.self, from: motionData) {
                        SectionCard(
                            title: "Техника конькового хода (Apple Watch)",
                            subtitle: "Экспериментально – по акселерометру запястья (\(motion.sampleRateHz) Гц)"
                        ) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                                miniStat("Ритм (ср.)", String(format: "%.0f цикл/мин", motion.avgCadencePerMin))
                                miniStat("Пик ритма", String(format: "%.0f цикл/мин", motion.peakCadencePerMin))
                                miniStat("Стабильность CV", motion.rhythmStabilityCVPercent.map { String(format: "%.1f%%", $0) } ?? "–")
                                miniStat("Падение к концу", motion.cadenceFadePercent.map { String(format: "%+.1f%%", $0) } ?? "–")
                            }
                        }
                    }

                    // Погода на тренировке (Open-Meteo + оценка скольжения)
                    SectionCard(title: "Погода и скольжение на трассе", subtitle: "Помогает отделить тяжёлую погоду от физической формы") {
                        if let w = store.weather(for: workout.id) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(w.summary)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("Скольжение \(w.glideScore)/100")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.cyan.opacity(0.18), in: Capsule())
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                                    miniStat("Температура", String(format: "%+.1f °C", w.temperatureC))
                                    miniStat("Влажность", String(format: "%.0f%%", w.humidityPercent))
                                    miniStat("Ветер", String(format: "%.1f м/с", w.windSpeedMps))
                                    miniStat("Снег", String(format: "%.1f см", w.snowfallCm))
                                }
                            }
                        } else {
                            HStack {
                                Text("Погода для этой тренировки ещё не загружена.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Загрузить по GPS") {
                                    Task { await store.fetchWeatherForWorkout(workout) }
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        Divider()

                        HStack {
                            Picker("Условия снега", selection: Binding(
                                get: { workout.snowCondition ?? .normal },
                                set: { newVal in
                                    workout.snowCondition = newVal
                                    store.updateWorkoutMetadata(workout)
                                }
                            )) {
                                ForEach(SnowCondition.allCases, id: \.self) { cond in
                                    Text(cond.displayName).tag(cond)
                                }
                            }
                        }
                    }
                }

                // Плавательный разбор
                if let swim = swimMetrics {
                    SectionCard(title: "Swim Engine – техника и темп", subtitle: "Алгоритм \(swim.calcVersion)") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                            miniStat("Ср. темп", swim.avgPacePer100mSec.map { "\(WorkoutExporters.formatPace($0))/100м" } ?? "–")
                            miniStat("SWOLF", swim.avgSwolf.map { String(format: "%.1f", $0) } ?? "–")
                            miniStat("Гребки/мин", swim.avgStrokeRatePerMin.map { String(format: "%.1f", $0) } ?? "–")
                            miniStat("Отдых", WorkoutExporters.formatDuration(swim.totalRestSec))
                            miniStat("Стиль", swim.dominantStrokeStyle.displayName)
                            miniStat("Дрейф SWOLF", swim.fatigueSwolfDriftPercent.map { String(format: "%+.1f%%", $0) } ?? "–")
                        }

                        if !swimLaps.isEmpty {
                            Chart(swimLaps) { lap in
                                if let swolf = lap.swolf {
                                    BarMark(
                                        x: .value("Бассейн", lap.lapIndex + 1),
                                        y: .value("SWOLF", swolf)
                                    )
                                    .foregroundStyle(.blue.gradient)
                                }
                            }
                            .frame(height: 160)
                        }
                    }
                }

                // График профиля высоты (если есть GPS)
                if let gps = track?.gpsPoints, gps.count >= 5 {
                    let step = max(1, gps.count / 120)
                    let sampled = stride(from: 0, to: gps.count, by: step).map { gps[$0] }
                    SectionCard(title: "Профиль высоты", subtitle: "По данным GPS / барометра") {
                        Chart(sampled, id: \.offsetSec) { pt in
                            AreaMark(
                                x: .value("Время (мин)", pt.offsetSec / 60.0),
                                y: .value("Высота (м)", pt.altitudeMeters)
                            )
                            .foregroundStyle(.teal.opacity(0.2))
                            LineMark(
                                x: .value("Время (мин)", pt.offsetSec / 60.0),
                                y: .value("Высота (м)", pt.altitudeMeters)
                            )
                            .foregroundStyle(.teal)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 170)
                    }
                }

                // График пульса
                if let hr = track?.hrPoints, hr.count >= 5 {
                    let step = max(1, hr.count / 120)
                    let sampled = stride(from: 0, to: hr.count, by: step).map { hr[$0] }
                    SectionCard(title: "График пульса", subtitle: "уд/мин по ходу тренировки") {
                        Chart(sampled, id: \.offsetSec) { pt in
                            LineMark(
                                x: .value("Время (мин)", pt.offsetSec / 60.0),
                                y: .value("Пульс", pt.bpm)
                            )
                            .foregroundStyle(.red)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 160)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle(workout.sportType.displayName)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.copyAIContext(for: workout)
                } label: {
                    Label("Для AI", systemImage: "sparkles")
                }

                if let track, !track.gpsPoints.isEmpty {
                    Button {
                        store.copyToClipboard(WorkoutExporters.exportGPX(workout: workout, track: track))
                    } label: {
                        Label("GPX", systemImage: "map")
                    }
                }
            }
        }
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}
