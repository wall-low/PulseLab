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
