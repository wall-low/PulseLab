import Foundation

/// Бесплатный клиент Open-Meteo (без API-ключа и без платного WeatherKit).
/// Поддерживает историческую погоду (forecast до 60 дней назад без задержки архива + archive для более старых дат)
/// и текущий прогноз скольжения с учётом накопленного свежего снега за последние 12 часов.
public enum OpenMeteoWeatherService {
    public enum WeatherError: Error, LocalizedError, Sendable {
        case badHTTPStatus(Int)
        case missingData

        public var errorDescription: String? {
            switch self {
            case .badHTTPStatus(let code): return "Open-Meteo HTTP \(code)"
            case .missingData: return "Open-Meteo не вернул данные за указанный час"
            }
        }
    }

    private struct HourlyResponse: Decodable {
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double?]
            let relative_humidity_2m: [Double?]
            let wind_speed_10m: [Double?]
            let snowfall: [Double?]
            let precipitation: [Double?]
            let weather_code: [Int?]
        }
        let hourly: Hourly
    }

    private struct CurrentWithHourlyResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let relative_humidity_2m: Double
            let wind_speed_10m: Double
            let snowfall: Double
            let precipitation: Double
            let weather_code: Int
        }
        struct Hourly: Decodable {
            let time: [String]
            let snowfall: [Double?]
        }
        let current: Current
        let hourly: Hourly?
    }

    /// Загружает фактическую погоду на час старта тренировки (включая накопленный снег за предыдущие 12 ч).
    public static func fetchWorkoutWeather(
        workoutID: UUID,
        latitude: Double,
        longitude: Double,
        date: Date
    ) async throws -> WorkoutWeather {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!

        let dayDF = DateFormatter()
        dayDF.dateFormat = "yyyy-MM-dd"
        dayDF.locale = Locale(identifier: "en_US_POSIX")
        dayDF.timeZone = TimeZone(secondsFromGMT: 0)

        let hourDF = DateFormatter()
        hourDF.dateFormat = "yyyy-MM-dd'T'HH:00"
        hourDF.locale = Locale(identifier: "en_US_POSIX")
        hourDF.timeZone = TimeZone(secondsFromGMT: 0)

        let prevDay = utcCal.date(byAdding: .day, value: -1, to: date) ?? date
        let startDateStr = dayDF.string(from: prevDay)
        let endDateStr = dayDF.string(from: date)
        let targetHourKey = hourDF.string(from: date)

        let ageDays = Date().timeIntervalSince(date) / 86_400.0
        // До 60 дней назад используем forecast API (нет 5-дневной задержки ERA5-архива); старше 60 дней – archive API
        let host = ageDays > 60.0 ? "archive-api.open-meteo.com/v1/archive" : "api.open-meteo.com/v1/forecast"
        let latStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), latitude)
        let lonStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), longitude)
        let urlStr = "https://\(host)?latitude=\(latStr)&longitude=\(lonStr)&start_date=\(startDateStr)&end_date=\(endDateStr)&hourly=temperature_2m,relative_humidity_2m,wind_speed_10m,snowfall,precipitation,weather_code&wind_speed_unit=ms&timezone=UTC"

        let data = try await fetchData(urlString: urlStr, timeout: 12)
        let decoded = try JSONDecoder().decode(HourlyResponse.self, from: data)

        guard let idx = decoded.hourly.time.firstIndex(of: targetHourKey),
              let temp = decoded.hourly.temperature_2m[safe: idx].flatMap({ $0 }),
              let hum = decoded.hourly.relative_humidity_2m[safe: idx].flatMap({ $0 }),
              let wind = decoded.hourly.wind_speed_10m[safe: idx].flatMap({ $0 }) else {
            throw WeatherError.missingData
        }

        // Накопленный свежий снег за последние 12 часов до старта тренировки
        let snowStart = max(0, idx - 11)
        let snow12h = (snowStart...idx).reduce(0.0) { acc, i in
            acc + (decoded.hourly.snowfall[safe: i].flatMap { $0 } ?? 0.0)
        }
        let precip = decoded.hourly.precipitation[safe: idx].flatMap { $0 } ?? 0
        let code = decoded.hourly.weather_code[safe: idx].flatMap { $0 } ?? 0

        let assessment = SkiWeatherEngine.assessGlide(
            temperatureC: temp,
            humidityPercent: hum,
            windSpeedMps: wind,
            snowfallCm: snow12h,
            precipitationMm: precip
        )

        return WorkoutWeather(
            workoutID: workoutID,
            temperatureC: temp,
            humidityPercent: hum,
            windSpeedMps: wind,
            snowfallCm: snow12h,
            precipitationMm: precip,
            weatherCode: code,
            glideScore: assessment.glideScore,
            glideRating: assessment.rating,
            summary: assessment.headline
        )
    }

    /// Загружает текущий прогноз скольжения с учётом снега, выпавшего за последние 12 часов.
    public static func fetchTodayGlideForecast(latitude: Double, longitude: Double) async throws -> GlideForecast {
        let latStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), latitude)
        let lonStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), longitude)
        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(latStr)&longitude=\(lonStr)&current=temperature_2m,relative_humidity_2m,wind_speed_10m,snowfall,precipitation,weather_code&hourly=snowfall&past_days=1&forecast_days=1&wind_speed_unit=ms&timezone=UTC"

        let data = try await fetchData(urlString: urlStr, timeout: 10)
        let decoded = try JSONDecoder().decode(CurrentWithHourlyResponse.self, from: data)
        let c = decoded.current

        let hourDF = DateFormatter()
        hourDF.dateFormat = "yyyy-MM-dd'T'HH:00"
        hourDF.locale = Locale(identifier: "en_US_POSIX")
        hourDF.timeZone = TimeZone(secondsFromGMT: 0)
        let nowHourKey = hourDF.string(from: Date())

        var snow12h = c.snowfall
        if let hourly = decoded.hourly, let idx = hourly.time.firstIndex(of: nowHourKey) {
            let start = max(0, idx - 11)
            snow12h = max(c.snowfall, (start...idx).reduce(0.0) { $0 + (hourly.snowfall[safe: $1].flatMap { $0 } ?? 0) })
        }

        return SkiWeatherEngine.assessGlide(
            temperatureC: c.temperature_2m,
            humidityPercent: c.relative_humidity_2m,
            windSpeedMps: c.wind_speed_10m,
            snowfallCm: snow12h,
            precipitationMm: c.precipitation
        )
    }

    private static func fetchData(urlString: String, timeout: TimeInterval) async throws -> Data {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WeatherError.badHTTPStatus(http.statusCode)
        }
        return data
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
