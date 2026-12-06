import Foundation

public enum GlideRating: String, Codable, Sendable {
    case fast = "fast"
    case good = "good"
    case moderate = "moderate"
    case heavy = "heavy"

    public var displayName: String {
        switch self {
        case .fast: return "Быстрое скольжение"
        case .good: return "Хорошее скольжение"
        case .moderate: return "Средние условия"
        case .heavy: return "Тяжёлая погода – лыжи не катят"
        }
    }
}

/// Погодные данные на момент и место лыжной тренировки (Open-Meteo, бесплатно и без API-ключа).
public struct WorkoutWeather: Codable, Equatable, Sendable {
    public let workoutID: UUID
    public var temperatureC: Double
    public var humidityPercent: Double
    public var windSpeedMps: Double
    public var snowfallCm: Double
    public var precipitationMm: Double
    public var weatherCode: Int
    public var glideScore: Int
    public var glideRating: GlideRating
    public var summary: String
    public var fetchedAt: Date

    public init(
        workoutID: UUID,
        temperatureC: Double,
        humidityPercent: Double,
        windSpeedMps: Double,
        snowfallCm: Double = 0,
        precipitationMm: Double = 0,
        weatherCode: Int = 0,
        glideScore: Int,
        glideRating: GlideRating,
        summary: String,
        fetchedAt: Date = Date()
    ) {
        self.workoutID = workoutID
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.windSpeedMps = windSpeedMps
        self.snowfallCm = snowfallCm
        self.precipitationMm = precipitationMm
        self.weatherCode = weatherCode
        self.glideScore = glideScore
        self.glideRating = glideRating
        self.summary = summary
        self.fetchedAt = fetchedAt
    }
}

/// Прогноз скольжения на сегодня по текущим погодным условиям.
public struct GlideForecast: Codable, Equatable, Sendable {
    public let temperatureC: Double
    public let humidityPercent: Double
    public let windSpeedMps: Double
    public let snowfallCm: Double
    public let precipitationMm: Double
    public let glideScore: Int
    public let rating: GlideRating
    public let headline: String
    public let advice: String
    public let suggestedSnow: SnowCondition
    public let fetchedAt: Date

    public init(
        temperatureC: Double,
        humidityPercent: Double,
        windSpeedMps: Double,
        snowfallCm: Double,
        precipitationMm: Double,
        glideScore: Int,
        rating: GlideRating,
        headline: String,
        advice: String,
        suggestedSnow: SnowCondition,
        fetchedAt: Date = Date()
    ) {
        self.temperatureC = temperatureC
        self.humidityPercent = humidityPercent
        self.windSpeedMps = windSpeedMps
        self.snowfallCm = snowfallCm
        self.precipitationMm = precipitationMm
        self.glideScore = glideScore
        self.rating = rating
        self.headline = headline
        self.advice = advice
        self.suggestedSnow = suggestedSnow
        self.fetchedAt = fetchedAt
    }
}

/// Персональная статистика: как погода влияет именно на твои лыжные тренировки.
public struct WeatherBucketStats: Identifiable, Codable, Equatable, Sendable {
    public var id: String { label }
    public let label: String
    public let workoutCount: Int
    public let avgSpeedKmh: Double
    public let avgSEI: Double?
    public let avgGlideScore: Double
}
