import SwiftUI
import Charts
import MapKit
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
        let events = (try? store.repository.fetchWorkoutEvents(workoutID: workout.id)) ?? []
        let hrPoints = track?.hrPoints ?? []
        let gpsPoints = track?.gpsPoints ?? []

        let zones = PerformanceEngine.calculateHeartRateZones(
            hrPoints: hrPoints,
            maxHeartRate: store.profile.maxHeartRate,
            restingHeartRate: store.profile.restingHeartRate,
            events: events
        )
        let runSplits: [SkiSplit] = (workout.sportType == .running && gpsPoints.count >= 5)
            ? SkiEngine.buildKilometerSplits(gpsPoints: gpsPoints, hrPoints: hrPoints, events: events)
            : []

        ScrollView {
            VStack(spacing: 16) {
                // 1. Карта GPS-маршрута (MapKit)
                if gpsPoints.count >= 2 {
                    WorkoutRouteMapCard(gpsPoints: gpsPoints, tint: workout.sportType.tintColor)
                }

                // 2. Основные KPI (адаптированы под вид спорта)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "Дистанция",
                        value: workout.distanceMeters.map { String(format: "%.2f км", $0 / 1000.0) } ?? "–",
                        subtitle: workout.elevationGainMeters.map { String(format: "+%.0f м набора", $0) },
                        systemImage: workout.sportType.symbolName,
                        tint: workout.sportType.tintColor
                    )
                    MetricCard(
                        title: "Время",
                        value: WorkoutExporters.formatDuration(workout.durationSec),
                        subtitle: workout.movingDurationSec.map { "Движение: \(WorkoutExporters.formatDuration($0))" },
                        systemImage: "clock.fill",
                        tint: .blue
                    )
                    if workout.sportType == .running, let paceText = averageRunPaceText {
                        MetricCard(
                            title: "Средний темп",
                            value: paceText,
                            subtitle: "мин / км",
                            systemImage: "speedometer",
                            tint: .orange
                        )
                    } else if let ski = skiMetrics {
                        MetricCard(
                            title: "Скорость",
                            value: String(format: "%.1f км/ч", ski.avgSpeedMps * 3.6),
                            subtitle: ski.sei.map { String(format: "SEI %.2f • Макс %.1f", $0, ski.maxSpeedMps * 3.6) },
                            helpText: "Средняя скорость в движении и индекс эффективности SEI (скорость с поправкой на подъёмы на 1 удар пульса).",
                            systemImage: "gauge.with.dots.needle.67percent",
                            tint: .cyan
                        )
                    }
                    MetricCard(
                        title: "Пульс",
                        value: workout.avgHeartRate.map { String(format: "%.0f уд", $0) } ?? "–",
                        subtitle: workout.maxHeartRate.map { String(format: "Макс: %.0f уд/мин", $0) },
                        systemImage: "heart.fill",
                        tint: .red
                    )
                    MetricCard(
                        title: "Нагрузка",
                        value: workout.effectiveIncludeInTrainingLoad
                            ? (workout.trimp.map { String(format: "%.0f", $0) } ?? "–")
                            : "Не учтена",
                        subtitle: workout.rpe.map { "Усилие Watch: \($0)/10" } ?? (workout.effectiveIncludeInTrainingLoad ? "TRIMP" : "Ходьба вне нагрузки"),
                        helpText: "Баллы нагрузки (TRIMP) по времени и пульсу + субъективная оценка усилия (1–10) с Apple Watch.",
                        systemImage: "flame.fill",
                        tint: workout.effectiveIncludeInTrainingLoad ? .orange : .gray
                    )
                    if let rpe = workout.rpe {
                        MetricCard(
                            title: "Тяжесть (RPE)",
                            value: "\(rpe) / 10",
                            subtitle: rpeLabel(rpe),
                            helpText: "Оценка тяжести тренировки (Effort Score 1–10) из Apple Watch / Здоровья.",
                            systemImage: "gauge.medium",
                            tint: rpe >= 8 ? .red : (rpe >= 5 ? .orange : .green)
                        )
                    }
                }

                // 3. Ленивая догрузка GPS/пульса для архивных тренировок
                #if os(iOS)
                if gpsPoints.isEmpty && (workout.sportType.isSki || workout.sportType == .running || workout.sportType == .cycling) {
                    Button {
                        Task { await store.loadDetailedTrackFromHealthKit(workoutID: workout.id) }
                    } label: {
                        Label(store.isBusy ? "Загрузка маршрута..." : "Загрузить карту, сплиты и зоны пульса", systemImage: "map.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy)
                }
                #endif

                // 4. Цветные пульсовые зоны Z1–Z5 (Карвонен %HRR)
                if zones.totalSec >= 30 {
                    HeartRateZonesCard(
                        zones: zones,
                        maxHR: store.profile.maxHeartRate,
                        restingHR: store.profile.restingHeartRate
                    )
                }

                // 5. Лыжный разбор: полоса рельефа + метрики + сплиты по км
                if let ski = skiMetrics {
                    if ski.isEstimatedWithoutGPS {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.cyan)
                            Text("Оценка без GPS-трека: скорость и SEI рассчитаны по общей дистанции и пульсу (без поправки на рельеф).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if !segments.isEmpty {
                        TerrainBreakdownCard(segments: segments, ski: ski)
                    }

                    if !ski.splits.isEmpty {
                        SplitsCard(title: "Сплиты по километрам", splits: ski.splits, isRunning: false)
                    }

                    if let motionJSON = track?.motionSummaryJSON,
                       let motionData = motionJSON.data(using: .utf8),
                       let motion = try? JSONDecoder().decode(SkiMotionSummary.self, from: motionData) {
                        SectionCard(title: "Ритм движений (Apple Watch)", subtitle: "Экспериментально • акселерометр") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                                miniStat("Средний ритм", String(format: "%.0f /мин", motion.avgCadencePerMin))
                                miniStat("Пик", String(format: "%.0f /мин", motion.peakCadencePerMin))
                                miniStat("Стабильность", motion.rhythmStabilityCVPercent.map { String(format: "%.1f%%", $0) } ?? "–")
                                miniStat("Спад к концу", motion.cadenceFadePercent.map { String(format: "%+.1f%%", $0) } ?? "–")
                            }
                        }
                    }

                    // Погода и скольжение
                    SectionCard(title: "Погода на трассе", subtitle: nil) {
                        if let w = store.weather(for: workout.id) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(w.summary).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(w.glideScore)/100")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.cyan.opacity(0.18), in: Capsule())
                                }
                                HStack(spacing: 8) {
                                    pill("thermometer.snowflake", String(format: "%+.1f°", w.temperatureC))
                                    pill("humidity.fill", String(format: "%.0f%%", w.humidityPercent))
                                    pill("wind", String(format: "%.1f м/с", w.windSpeedMps))
                                    if w.snowfallCm > 0 {
                                        pill("cloud.snow.fill", String(format: "%.1f см", w.snowfallCm))
                                    }
                                }
                            }
                        } else {
                            Button("Загрузить погоду по GPS") {
                                Task { await store.fetchWeatherForWorkout(workout) }
                            }
                            .buttonStyle(.bordered)
                        }

                        Picker("Снег", selection: Binding(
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

                // 6. Беговые сплиты по километрам
                if !runSplits.isEmpty {
                    SplitsCard(title: "Сплиты по километрам", splits: runSplits, isRunning: true)
                }

                // 7. Плавательный разбор
                if let swim = swimMetrics {
                    SectionCard(title: "Плавание", subtitle: swim.dominantStrokeStyle.displayName) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                            miniStat("Темп", swim.avgPacePer100mSec.map { "\(WorkoutExporters.formatPace($0))/100м" } ?? "–")
                            miniStat("SWOLF", swim.avgSwolf.map { String(format: "%.1f", $0) } ?? "–")
                            miniStat("Гребки/мин", swim.avgStrokeRatePerMin.map { String(format: "%.1f", $0) } ?? "–")
                            miniStat("Отдых", WorkoutExporters.formatDuration(swim.totalRestSec))
                        }

                        if !swimLaps.isEmpty {
                            Chart(swimLaps) { lap in
                                if let swolf = lap.swolf {
                                    BarMark(x: .value("Бассейн", lap.lapIndex + 1), y: .value("SWOLF", swolf))
                                        .foregroundStyle(.blue.gradient)
                                }
                            }
                            .frame(height: 150)
                        }
                    }
                }

                // 8. График скорости (км/ч)
                if gpsPoints.count >= 5 {
                    let step = max(1, gpsPoints.count / 120)
                    let sampled = stride(from: 0, to: gpsPoints.count, by: step).map { gpsPoints[$0] }
                    SectionCard(title: "Скорость (км/ч)", subtitle: nil) {
                        Chart(sampled, id: \.offsetSec) { pt in
                            AreaMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("км/ч", max(0, pt.speedMps * 3.6)))
                                .foregroundStyle(workout.sportType.tintColor.opacity(0.18))
                            LineMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("км/ч", max(0, pt.speedMps * 3.6)))
                                .foregroundStyle(workout.sportType.tintColor)
                                .interpolationMethod(.catmullRom)
                        }
                        .frame(height: 150)
                    }

                    // 9. Профиль высоты
                    SectionCard(title: "Рельеф (высота, м)", subtitle: nil) {
                        Chart(sampled, id: \.offsetSec) { pt in
                            AreaMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("м", pt.altitudeMeters))
                                .foregroundStyle(.teal.opacity(0.2))
                            LineMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("м", pt.altitudeMeters))
                                .foregroundStyle(.teal)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 140)
                    }
                }

                // 10. График пульса
                if hrPoints.count >= 5 {
                    let step = max(1, hrPoints.count / 120)
                    let sampled = stride(from: 0, to: hrPoints.count, by: step).map { hrPoints[$0] }
                    SectionCard(title: "Пульс (уд/мин)", subtitle: nil) {
                        Chart(sampled, id: \.offsetSec) { pt in
                            AreaMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("уд", pt.bpm))
                                .foregroundStyle(.red.opacity(0.15))
                            LineMark(x: .value("Мин", pt.offsetSec / 60.0), y: .value("уд", pt.bpm))
                                .foregroundStyle(.red)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 140)
                    }
                }

                // Компактный тумблер учёта в нагрузке
                HStack {
                    Toggle("Учитывать в тренировочной нагрузке", isOn: Binding(
                        get: { workout.effectiveIncludeInTrainingLoad },
                        set: { newVal in
                            workout.includeInTrainingLoad = newVal
                            store.updateWorkoutMetadata(workout)
                        }
                    ))
                    .font(.subheadline)
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(16)
        }
        .navigationTitle(workout.sportType.displayName)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.copyAIContext(for: workout) } label: {
                    Label("Для AI", systemImage: "sparkles")
                }
                if let track, !track.gpsPoints.isEmpty {
                    Button { store.copyToClipboard(WorkoutExporters.exportGPX(workout: workout, track: track)) } label: {
                        Label("GPX", systemImage: "map")
                    }
                }
            }
        }
    }

    private var averageRunPaceText: String? {
        guard let dist = workout.distanceMeters, dist >= 200 else { return nil }
        let dur = workout.movingDurationSec ?? workout.durationSec
        guard dur > 30 else { return nil }
        let secPerKm = Int(((dur / dist) * 1000.0).rounded())
        return String(format: "%d:%02d", secPerKm / 60, secPerKm % 60)
    }

    private func rpeLabel(_ rpe: Int) -> String {
        switch rpe {
        case ...3: return "Лёгкая"
        case 4...5: return "Умеренная"
        case 6...7: return "Тяжёлая"
        case 8...9: return "Очень тяжёлая"
        default: return "Максимальная"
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

    private func pill(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2).foregroundStyle(.cyan)
            Text(text).font(.caption.weight(.medium)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }
}

// MARK: - Visual Subcomponents (Apple Fitness Style)

private struct WorkoutRouteMapCard: View {
    let gpsPoints: [GPSPoint]
    let tint: Color

    private var coordinates: [CLLocationCoordinate2D] {
        let step = max(1, gpsPoints.count / 350)
        return stride(from: 0, to: gpsPoints.count, by: step).map {
            CLLocationCoordinate2D(latitude: gpsPoints[$0].latitude, longitude: gpsPoints[$0].longitude)
        }
    }

    var body: some View {
        let coords = coordinates
        Map {
            MapPolyline(coordinates: coords)
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let first = coords.first {
                Annotation("", coordinate: first) {
                    Circle().fill(.green).frame(width: 10, height: 10).overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if let last = coords.last {
                Annotation("", coordinate: last) {
                    Circle().fill(.red).frame(width: 10, height: 10).overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic))
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct HeartRateZonesCard: View {
    let zones: HeartRateZoneSummary
    let maxHR: Double
    let restingHR: Double

    private var items: [(zone: String, range: String, sec: Double, color: Color)] {
        let b = PerformanceEngine.heartRateZoneBounds(maxHeartRate: maxHR, restingHeartRate: restingHR)
        return [
            ("Z1", "<\(b[0])", zones.zone1Sec, .gray),
            ("Z2", "\(b[0])–\(b[1])", zones.zone2Sec, .blue),
            ("Z3", "\(b[1])–\(b[2])", zones.zone3Sec, .green),
            ("Z4", "\(b[2])–\(b[3])", zones.zone4Sec, .orange),
            ("Z5", "\(b[3])+", zones.zone5Sec, .red)
        ]
    }

    var body: some View {
        let total = max(1, zones.totalSec)
        SectionCard(title: "Пульсовые зоны (Карвонен)", subtitle: "HRmax \(Int(maxHR)) • Покой \(Int(restingHR))") {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(items, id: \.zone) { item in
                        let frac = item.sec / total
                        if frac > 0.01 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(item.color)
                                .frame(width: max(4, (geo.size.width - 8) * frac))
                        }
                    }
                }
            }
            .frame(height: 14)

            VStack(spacing: 6) {
                ForEach(items, id: \.zone) { item in
                    let pct = (item.sec / total) * 100.0
                    HStack(spacing: 8) {
                        Text(item.zone)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(item.color)
                            .frame(width: 22, alignment: .leading)
                        Text(item.range)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 54, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.06))
                                Capsule().fill(item.color)
                                    .frame(width: max(0, geo.size.width * (item.sec / total)))
                            }
                        }
                        .frame(height: 7)
                        Text(String(format: "%.0f%%", pct))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .frame(width: 34, alignment: .trailing)
                        Text(WorkoutExporters.formatDuration(item.sec))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
    }
}

private struct TerrainBreakdownCard: View {
    let segments: [WorkoutSegment]
    let ski: SkiMetrics

    var body: some View {
        let climbDist = segments.filter { $0.terrainType == .climb }.reduce(0.0) { $0 + $1.distanceMeters }
        let flatDist = segments.filter { $0.terrainType == .flat }.reduce(0.0) { $0 + $1.distanceMeters }
        let descDist = segments.filter { $0.terrainType == .descent }.reduce(0.0) { $0 + $1.distanceMeters }
        let total = max(1, climbDist + flatDist + descDist)

        SectionCard(title: "Рельеф трассы", subtitle: ski.cardiovascularDriftPercent.map { String(format: "Дрейф пульса: %+.1f%%", $0) }) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if climbDist > 0 {
                        RoundedRectangle(cornerRadius: 4).fill(.orange)
                            .frame(width: max(4, (geo.size.width - 4) * (climbDist / total)))
                    }
                    if flatDist > 0 {
                        RoundedRectangle(cornerRadius: 4).fill(.cyan)
                            .frame(width: max(4, (geo.size.width - 4) * (flatDist / total)))
                    }
                    if descDist > 0 {
                        RoundedRectangle(cornerRadius: 4).fill(.green)
                            .frame(width: max(4, (geo.size.width - 4) * (descDist / total)))
                    }
                }
            }
            .frame(height: 12)

            HStack(spacing: 10) {
                terrainStat("Подъём", dist: climbDist, pct: climbDist / total * 100, speed: ski.climbAvgSpeedMps, color: .orange)
                terrainStat("Равнина", dist: flatDist, pct: flatDist / total * 100, speed: ski.flatAvgSpeedMps, color: .cyan)
                terrainStat("Спуск", dist: descDist, pct: descDist / total * 100, speed: ski.descentAvgSpeedMps, color: .green)
            }
        }
    }

    private func terrainStat(_ title: String, dist: Double, pct: Double, speed: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).font(.caption2.weight(.semibold))
            }
            Text(speed.map { String(format: "%.1f км/ч", $0 * 3.6) } ?? "–")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
            Text(String(format: "%.0f%% • %.1f км", pct, dist / 1000.0))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct SplitsCard: View {
    let title: String
    let splits: [SkiSplit]
    let isRunning: Bool

    var body: some View {
        let maxSpeed = max(0.1, splits.map(\.avgSpeedMps).max() ?? 1.0)

        SectionCard(title: title, subtitle: nil) {
            VStack(spacing: 8) {
                ForEach(splits, id: \.kilometerIndex) { split in
                    HStack(spacing: 8) {
                        Text("\(split.kilometerIndex)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, alignment: .leading)

                        Text(splitSpeedText(split))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .frame(width: isRunning ? 52 : 62, alignment: .leading)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.06))
                                Capsule().fill(isRunning ? Color.orange.gradient : Color.cyan.gradient)
                                    .frame(width: max(8, geo.size.width * min(1.0, split.avgSpeedMps / maxSpeed)))
                            }
                        }
                        .frame(height: 8)

                        if split.elevationGainMeters >= 2 {
                            Text(String(format: "+%.0fм", split.elevationGainMeters))
                                .font(.caption2)
                                .foregroundStyle(.teal)
                                .monospacedDigit()
                                .frame(width: 36, alignment: .trailing)
                        }

                        if let hr = split.avgHeartRate {
                            Text(String(format: "%.0f", hr))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.red)
                                .monospacedDigit()
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func splitSpeedText(_ split: SkiSplit) -> String {
        if isRunning {
            guard split.avgSpeedMps > 0.5 else { return "–" }
            let secPerKm = Int((1000.0 / split.avgSpeedMps).rounded())
            return String(format: "%d:%02d", secPerKm / 60, secPerKm % 60)
        }
        return String(format: "%.1f км/ч", split.avgSpeedMps * 3.6)
    }
}
