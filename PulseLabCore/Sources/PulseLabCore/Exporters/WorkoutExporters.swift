import Foundation

public enum WorkoutExporters {
    /// Экспорт списка тренировок в CSV.
    public static func exportWorkoutsCSV(_ workouts: [Workout]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [
            "id,sport,start_date,duration_sec,moving_sec,distance_m,elev_gain_m,avg_hr,max_hr,trimp,snow_condition,temp_c,notes"
        ]
        func fmt(_ v: Double?) -> String {
            guard let v else { return "" }
            return String(format: "%.1f", v)
        }
        for w in workouts {
            let escapedNotes = (w.notes ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let cols: [String] = [
                w.id.uuidString,
                w.sportType.rawValue,
                iso.string(from: w.startDate),
                String(format: "%.1f", w.durationSec),
                fmt(w.movingDurationSec),
                fmt(w.distanceMeters),
                fmt(w.elevationGainMeters),
                fmt(w.avgHeartRate),
                fmt(w.maxHeartRate),
                fmt(w.trimp),
                w.snowCondition?.rawValue ?? "",
                fmt(w.temperatureCelsius),
                "\"\(escapedNotes)\""
            ]
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    /// Экспорт тренировки с GPS и пульсом в GPX 1.1 (совместимо со Strava / Garmin).
    public static func exportGPX(workout: Workout, track: WorkoutTrack) -> String {
        let iso = ISO8601DateFormatter()
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="PulseLab" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
          <metadata>
            <name>\(workout.sportType.displayName)</name>
            <time>\(iso.string(from: workout.startDate))</time>
          </metadata>
          <trk>
            <name>\(workout.sportType.displayName)</name>
            <type>\(workout.sportType.rawValue)</type>
            <trkseg>
        """

        let sortedHR = track.hrPoints.sorted { $0.offsetSec < $1.offsetSec }
        var hrIdx = 0

        for pt in track.gpsPoints {
            let ptDate = workout.startDate.addingTimeInterval(pt.offsetSec)
            while hrIdx + 1 < sortedHR.count && abs(sortedHR[hrIdx + 1].offsetSec - pt.offsetSec) < abs(sortedHR[hrIdx].offsetSec - pt.offsetSec) {
                hrIdx += 1
            }
            let hrXML: String
            if hrIdx < sortedHR.count && abs(sortedHR[hrIdx].offsetSec - pt.offsetSec) <= 15.0 {
                hrXML = "\n        <extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>\(Int(sortedHR[hrIdx].bpm.rounded()))</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>"
            } else {
                hrXML = ""
            }
            xml += """
                  <trkpt lat="\(String(format: "%.6f", pt.latitude))" lon="\(String(format: "%.6f", pt.longitude))">
                    <ele>\(String(format: "%.1f", pt.altitudeMeters))</ele>
                    <time>\(iso.string(from: ptDate))</time>\(hrXML)
                  </trkpt>
            """
        }

        xml += """
            </trkseg>
          </trk>
        </gpx>
        """
        return xml
    }

    /// Экспорт готового компактного отчёта для вставки в любой AI-чат (ChatGPT, Claude, Gemini) в 1 клик.
    public static func exportAIContext(
        workout: Workout,
        skiMetrics: SkiMetrics?,
        segments: [WorkoutSegment],
        swimMetrics: SwimMetrics?,
        recentPerformance: DailyPerformance?
    ) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var out: [String] = []
        out.append("# PulseLab Workout Report")
        out.append("- Вид спорта: \(workout.sportType.displayName)")
        out.append("- Дата: \(df.string(from: workout.startDate))")
        out.append("- Длительность: \(formatDuration(workout.durationSec))" + (workout.movingDurationSec.map { " (в движении: \(formatDuration($0)))" } ?? ""))
        if let dist = workout.distanceMeters {
            out.append(String(format: "- Дистанция: %.2f км", dist / 1000.0))
        }
        if let gain = workout.elevationGainMeters {
            out.append(String(format: "- Набор высоты: %.0f м", gain))
        }
        if let avgHR = workout.avgHeartRate {
            out.append(String(format: "- Пульс ср/макс: %.0f / %.0f уд/мин", avgHR, workout.maxHeartRate ?? avgHR))
        }
        if let trimp = workout.trimp {
            out.append(String(format: "- TRIMP: %.1f", trimp))
        }
        if let rpe = workout.rpe {
            out.append("- Субъективная тяжесть (Apple Watch Effort): \(rpe) / 10")
        }
        if let snow = workout.snowCondition {
            out.append("- Условия снега: \(snow.displayName)")
        }
        if let temp = workout.temperatureCelsius {
            out.append(String(format: "- Температура: %.1f °C", temp))
        }

        if let ski = skiMetrics {
            out.append("\n## Ski Engine (\(ski.calcVersion))")
            out.append(String(format: "- Средняя скорость: %.1f км/ч (макс: %.1f км/ч)", ski.avgSpeedMps * 3.6, ski.maxSpeedMps * 3.6))
            out.append(String(format: "- Grade-Adjusted Speed: %.1f км/ч", ski.gradeAdjustedSpeedMps * 3.6))
            if let sei = ski.sei {
                out.append(String(format: "- Ski Efficiency Index (SEI): %.2f м/мин/уд", sei))
            }
            if let c = ski.climbAvgSpeedMps {
                out.append(String(format: "- Скорость на подъёмах: %.1f км/ч", c * 3.6))
            }
            if let f = ski.flatAvgSpeedMps {
                out.append(String(format: "- Скорость на равнине: %.1f км/ч", f * 3.6))
            }
            if let drift = ski.cardiovascularDriftPercent {
                out.append(String(format: "- Cardiovascular Drift: %.1f%%", drift))
            }
            if let fade = ski.lateFadePercent {
                out.append(String(format: "- Падение скорости к финишу: %.1f%%", fade))
            }
            if !segments.isEmpty {
                let climbs = segments.filter { $0.terrainType == .climb }
                out.append("- Участков рельефа: \(segments.count) (подъёмов: \(climbs.count))")
            }
        }

        if let swim = swimMetrics {
            out.append("\n## Swim Engine (\(swim.calcVersion))")
            if let pool = swim.poolLengthMeters {
                out.append(String(format: "- Бассейн: %.0f м (%d отрезков)", pool, swim.lapCount))
            }
            if let pace = swim.avgPacePer100mSec {
                out.append("- Средний темп: \(formatPace(pace)) /100м")
            }
            if let swolf = swim.avgSwolf {
                out.append(String(format: "- Средний SWOLF: %.1f", swolf))
            }
            if let sr = swim.avgStrokeRatePerMin {
                out.append(String(format: "- Частота гребков: %.1f /мин", sr))
            }
            if let drift = swim.fatigueSwolfDriftPercent {
                out.append(String(format: "- Рост SWOLF к концу (усталость): %.1f%%", drift))
            }
            out.append("- Основной стиль: \(swim.dominantStrokeStyle.displayName)")
        }

        if let perf = recentPerformance {
            out.append("\n## Форма на день тренировки (\(perf.dateKey))")
            out.append(String(format: "- ATL (усталость): %.1f | CTL (форма): %.1f | TSB (свежесть): %.1f", perf.atl, perf.ctl, perf.tsb))
            if let rec = perf.recoveryScore {
                out.append(String(format: "- Recovery Score: %.0f / 100", rec))
            }
        }

        return out.joined(separator: "\n")
    }

    /// Полный структурированный промпт для ИИ по записи ЭКГ Apple Watch (с профилем, R-R анализом и контекстом тренировок).
    public static func exportECGForAI(
        recording: ECGRecording,
        profile: AthleteProfile,
        recentWorkouts: [Workout],
        recentBiometrics: [DailyBiometrics]
    ) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short

        let ageText = profile.ageYears.map { "\($0) лет" } ?? "не указан"
        let sexText = profile.biologicalSex == .male ? "мужчина" : (profile.biologicalSex == .female ? "женщина" : "не указан")
        let heightText = profile.heightCm.map { String(format: "%.0f см", $0) } ?? "–"
        let weightText = profile.weightKg.map { String(format: "%.1f кг", $0) } ?? "–"

        var out: [String] = [
            "Ты спортивный физиолог и специалист по анализу ЭКГ у спортсменов.",
            "ЗАДАЧА: Не ограничивайся шаблонной отпиской «обратитесь к врачу». Дай предметный, честный разбор по пунктам:",
            "1) Оценка регулярности ритма и R-R интервалов (укладывается ли это в дыхательную синусовую аритмию / норму молодого спортсмена или есть подозрительные паузы / внеочередные удары).",
            "2) Как эта запись соотносится с моей недавней тренировочной нагрузкой, сном и ночными показателями.",
            "3) Что здесь выглядит как норма «спортивного сердца», а на какие конкретные детали стоит обратить внимание и какие именно обследования (12-канальное ЭКГ, ЭхоКГ, Холтер) имеет смысл обсудить с кардиологом при сомнениях.",
            "(Я понимаю, что это одноканальное ЭКГ отведения I с Apple Watch, а не медицинский диагноз.)",
            "",
            "## Профиль спортсмена",
            "- Пол / возраст: \(sexText), \(ageText)",
            "- Рост / вес: \(heightText), \(weightText)",
            String(format: "- ЧСС макс / покой / порог: %.0f / %.0f / %.0f уд/мин", profile.maxHeartRate, profile.restingHeartRate, profile.thresholdHeartRate),
            "",
            "## Запись ЭКГ (Apple Watch, Lead I)",
            "- Дата и время: \(df.string(from: recording.startDate))",
            String(format: "- Длительность / частота: %.0f сек / %.0f Гц", recording.durationSec, recording.samplingFrequencyHz),
            "- Классификация Apple: \(recording.localizedClassification) (\(recording.classification))"
        ]

        if let hr = recording.avgHeartRateBpm {
            out.append(String(format: "- Средний пульс на ленте: %.0f уд/мин", hr))
        }
        if !recording.symptoms.isEmpty {
            out.append("- Отмеченные симптомы: \(recording.symptoms.joined(separator: ", "))")
        }
        if let rr = recording.rrSummary {
            out.append("- Автоанализ R-R по сырому сигналу: \(rr.beatCount) ударов, ср. R-R \(String(format: "%.0f мс", rr.meanRRMs)) (мин \(String(format: "%.0f", rr.minRRMs)) / макс \(String(format: "%.0f", rr.maxRRMs)) мс)")
            out.append(String(format: "- Вариабельность на ленте: RMSSD %.1f мс | SDNN %.1f мс | резких отклонений R-R (>22%%): %d | качество сигнала: %@", rr.rmssdMs, rr.sdnnMs, rr.irregularBeatsCount, rr.signalQuality))
        }

        out.append("")
        out.append("## Ночная биометрия (последние 7 дней vs 30-дн. норма)")
        let bio30 = Array(recentBiometrics.suffix(30))
        let bio7 = Array(recentBiometrics.suffix(7))
        func avgOpt(_ arr: [Double]) -> Double? { arr.isEmpty ? nil : arr.reduce(0, +) / Double(arr.count) }
        if let rhr7 = avgOpt(bio7.compactMap(\.restingHeartRateBpm)), let rhr30 = avgOpt(bio30.compactMap(\.restingHeartRateBpm)) {
            out.append(String(format: "- Пульс покоя (RHR): %.1f уд/мин (норма 30 дн.: %.1f)", rhr7, rhr30))
        }
        if let hrv7 = avgOpt(bio7.compactMap(\.effectiveHRVMs)), let hrv30 = avgOpt(bio30.compactMap(\.effectiveHRVMs)) {
            let label = bio7.last?.usesRMSSD == true ? "HRV RMSSD" : "HRV SDNN"
            out.append(String(format: "- %@: %.1f мс (норма 30 дн.: %.1f)", label, hrv7, hrv30))
        }
        if let slp7 = avgOpt(bio7.compactMap(\.sleepTotalMinutes)) {
            out.append(String(format: "- Сон (ср. за 7 дн.): %.1f ч", slp7 / 60.0))
        }
        if let temp = bio7.last?.wristTempDeltaC {
            out.append(String(format: "- Температура запястья (отклонение): %+.2f °C", temp))
        }
        if let resp = bio7.last?.respiratoryRate {
            out.append(String(format: "- Частота дыхания во сне: %.1f /мин", resp))
        }
        if let vo2 = bio30.compactMap(\.vo2Max).last {
            out.append(String(format: "- VO2Max: %.1f мл/кг/мин", vo2))
        }

        out.append("")
        out.append("## Тренировки вокруг даты ЭКГ (±3 дня)")
        let lo = recording.startDate.addingTimeInterval(-3 * 86400)
        let hi = recording.startDate.addingTimeInterval(1 * 86400)
        let nearby = recentWorkouts.filter { !$0.isDeleted && $0.startDate >= lo && $0.startDate <= hi }.prefix(6)
        if nearby.isEmpty {
            out.append("- Тренировок за последние 3 дня до записи не найдено.")
        } else {
            for w in nearby {
                let hrsBefore = recording.startDate.timeIntervalSince(w.endDate) / 3600.0
                let rel = hrsBefore >= 0 ? String(format: "за %.1f ч до ЭКГ", hrsBefore) : String(format: "через %.1f ч после ЭКГ", -hrsBefore)
                let hrStr = w.avgHeartRate.map { String(format: "ср.пульс %.0f", $0) } ?? ""
                let hrrStr = w.heartRateRecovery1Min.map { String(format: "HRR1м -%.0f", $0) } ?? ""
                let rpeStr = w.rpe.map { "RPE \($0)/10" } ?? ""
                out.append("- \(w.sportType.displayName) (\(rel)): \(formatDuration(w.durationSec)) \(hrStr) \(hrrStr) \(rpeStr)")
            }
        }

        return out.joined(separator: "\n")
    }

    /// CSV сырой ленты ЭКГ (время в сек, напряжение Lead I в мкВ) для анализа скриптом или врачом.
    public static func exportECGCSV(recording: ECGRecording) -> String {
        var lines = ["time_sec,lead_I_microvolts"]
        let hz = max(1.0, recording.samplingFrequencyHz)
        lines.reserveCapacity(recording.voltageMicrovolts.count + 1)
        for (idx, uv) in recording.voltageMicrovolts.enumerated() {
            lines.append(String(format: "%.5f,%.2f", Double(idx) / hz, uv))
        }
        return lines.joined(separator: "\n")
    }

    public static func formatDuration(_ sec: Double) -> String {
        let total = Int(sec.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    public static func formatPace(_ secPer100: Double) -> String {
        let total = Int(secPer100.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
