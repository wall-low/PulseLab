import Foundation

/// Движок ориентировочной оценки условий катания (скольжения + внешних факторов) по погоде
/// и персонального анализа зависимости скорости/SEI от погодных условий.
public enum SkiWeatherEngine {
    /// Плавная (без резких скачков на границах температур) оценка условий катания (0–100).
    /// Учитывает температуру, накопленный свежий снег за 12 ч, влажность и ветер.
    public static func assessGlide(
        temperatureC: Double,
        humidityPercent: Double,
        windSpeedMps: Double,
        snowfallCm: Double,
        precipitationMm: Double
    ) -> GlideForecast {
        var score = 92.0
        var reasons: [String] = []
        var suggestedSnow: SnowCondition = .normal

        // 1. Плавный температурный штраф (оптимум скольжения: -2 ... -8 °C)
        if temperatureC > -2.0 {
            // Плавный рост штрафа от -2 °C (0) до +2 °C (-34)
            let warmPenalty = min(38.0, (temperatureC - (-2.0)) * 8.5)
            score -= warmPenalty
            if temperatureC > 0.5 {
                reasons.append("плюсовая температура (влажный подсасывающий снег)")
                suggestedSnow = .wet
            } else if temperatureC > -1.0 {
                reasons.append("около нуля (глянец или влажная трасса)")
                suggestedSnow = humidityPercent > 82 ? .wet : .icy
            } else {
                suggestedSnow = .normal
            }
        } else if temperatureC >= -8.0 {
            suggestedSnow = .fast
        } else {
            // Плавный рост штрафа ниже -8 °C: сначала мягко до -13 °C, затем сильнее в перемороженный снег
            let belowOpt = -8.0 - temperatureC
            let coldPenalty = belowOpt <= 5.0
                ? belowOpt * 2.2
                : 11.0 + min(36.0, (belowOpt - 5.0) * 3.2)
            score -= coldPenalty
            if temperatureC < -13.0 {
                reasons.append("сильный мороз (тупой перемороженный снег)")
                suggestedSnow = .slow
            } else {
                reasons.append("умеренный мороз")
                suggestedSnow = .normal
            }
        }

        // 2. Свежий снег за последние 12 часов (главный фактор мягкой/вязкой трассы)
        if snowfallCm >= 3.0 {
            score -= 26
            reasons.append(String(format: "свежий снег %.1f см за 12 ч (мягкая трасса)", snowfallCm))
            suggestedSnow = .fresh
        } else if snowfallCm >= 0.8 {
            score -= 14
            reasons.append(String(format: "свежий снег %.1f см за 12 ч", snowfallCm))
            suggestedSnow = .fresh
        } else if precipitationMm >= 0.5 && temperatureC >= -1.0 {
            score -= 20
            reasons.append("мокрые осадки")
            suggestedSnow = .wet
        }

        // 3. Влажность (умеренный вес – в основном около нуля)
        if humidityPercent >= 88 && temperatureC > -3.0 {
            score -= 8
            reasons.append("высокая влажность (\(Int(humidityPercent))%)")
        }

        // 4. Ветер (внешнее аэродинамическое сопротивление и перемёты, не прямое трение лыж)
        if windSpeedMps >= 8.0 {
            score -= 15
            reasons.append(String(format: "сильный ветер %.1f м/с", windSpeedMps))
        } else if windSpeedMps >= 5.0 {
            score -= 7
            reasons.append(String(format: "ветер %.1f м/с", windSpeedMps))
        }

        let clamped = max(10, min(100, Int(score.rounded())))
        let rating: GlideRating
        let headline: String
        let advice: String

        switch clamped {
        case 80...100:
            rating = .fast
            headline = "Отличное скольжение – лыжи будут лететь"
            advice = "Идеальный день для темповой тренировки, контрольных отрезков и сравнения SEI."
        case 62..<80:
            rating = .good
            headline = "Хорошие рабочие условия"
            advice = reasons.isEmpty
                ? "Ровное предсказуемое скольжение, подходит для любых тренировок."
                : "Рабочие условия, но учитывай: \(reasons.joined(separator: ", "))."
        case 42..<62:
            rating = .moderate
            headline = "Умеренно тяжёлые условия"
            advice = "Факторы торможения: \(reasons.joined(separator: ", ")). Скорость будет ниже нормы – держи контроль по пульсу."
        default:
            rating = .heavy
            headline = "Тяжёлая погода – лыжи не катят"
            advice = "Основные причины: \(reasons.joined(separator: ", ")). Не гонись за скоростью и SEI, работай строго в целевых пульсовых зонах."
        }

        return GlideForecast(
            temperatureC: temperatureC,
            humidityPercent: humidityPercent,
            windSpeedMps: windSpeedMps,
            snowfallCm: snowfallCm,
            precipitationMm: precipitationMm,
            glideScore: clamped,
            rating: rating,
            headline: headline,
            advice: advice,
            suggestedSnow: suggestedSnow
        )
    }

    /// Анализирует историю лыжных тренировок и показывает, в какую погоду у атлета выше скорость и SEI.
    public static func analyzePersonalWeatherImpact(
        workouts: [Workout],
        skiMetricsByID: [UUID: SkiMetrics],
        weatherByID: [UUID: WorkoutWeather]
    ) -> [WeatherBucketStats] {
        struct Entry {
            let bucket: String
            let speedKmh: Double
            let sei: Double?
            let glideScore: Double
        }

        var entries: [Entry] = []
        for w in workouts where w.sportType.isSki && !w.isDeleted {
            guard let weather = weatherByID[w.id], let ski = skiMetricsByID[w.id] else { continue }
            let bucket: String
            if weather.snowfallCm >= 1.0 {
                bucket = "Свежий снег (≥ 1 см)"
            } else if weather.temperatureC > -1.0 {
                bucket = "Тепло (> −1 °C)"
            } else if weather.temperatureC >= -8.0 {
                bucket = "Оптимум (−1...−8 °C)"
            } else if weather.temperatureC >= -13.0 {
                bucket = "Прохладно (−8...−13 °C)"
            } else {
                bucket = "Мороз (< −13 °C)"
            }
            entries.append(Entry(
                bucket: bucket,
                speedKmh: ski.avgSpeedMps * 3.6,
                sei: ski.sei,
                glideScore: Double(weather.glideScore)
            ))
        }

        let grouped = Dictionary(grouping: entries, by: \.bucket)
        return grouped.map { label, items in
            let avgSpeed = items.map(\.speedKmh).reduce(0, +) / Double(items.count)
            let seis = items.compactMap(\.sei)
            let avgSEI = seis.isEmpty ? nil : seis.reduce(0, +) / Double(seis.count)
            let avgGlide = items.map(\.glideScore).reduce(0, +) / Double(items.count)
            return WeatherBucketStats(
                label: label,
                workoutCount: items.count,
                avgSpeedKmh: avgSpeed,
                avgSEI: avgSEI,
                avgGlideScore: avgGlide
            )
        }.sorted { lhs, rhs in
            if let lSEI = lhs.avgSEI, let rSEI = rhs.avgSEI {
                return lSEI > rSEI
            }
            return lhs.avgSpeedKmh > rhs.avgSpeedKmh
        }
    }
}
