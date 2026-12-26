import Foundation

public struct GarminSyncReport: Sendable {
    public let importedWorkouts: Int
    public let withFullFIT: Int
    public let updatedBiometricsDays: Int
}

public enum GarminAPIError: LocalizedError {
    case emptyKey
    case authFailed(Int)
    case requestFailed(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .emptyKey: return "Вставь Garmin Personal API Key"
        case .authFailed(let code): return "Garmin отклонил ключ (HTTP \(code)). Проверь ключ или срок его действия."
        case .requestFailed(let code): return "Ошибка Garmin API (HTTP \(code))"
        case .invalidResponse: return "Неожиданный ответ от Garmin Personal API"
        }
    }
}

/// Прямой клиент официального Garmin Connect Personal API (`https://personal.connectapi.garmin.com`).
/// Забирает список тренировок, оригинальные .FIT-файлы (GPS, рельеф, круги, посекундный пульс) и HRV.
public enum GarminPersonalAPIService {
    private static let baseURL = "https://personal.connectapi.garmin.com"

    /// Обмен Personal API Key на временный Bearer-токен (действует до 24 ч).
    public static func fetchAccessToken(apiKey: String) async throws -> String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GarminAPIError.emptyKey }

        guard let url = URL(string: "\(baseURL)/personalapitoken-service/personal-api/personal-api-key/token") else {
            throw GarminAPIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("ApiKey \(trimmed)", forHTTPHeaderField: "Authorization")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 20

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw GarminAPIError.authFailed(code)
        }

        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let token = obj["access_token"] as? String, !token.isEmpty { return token }
            if let token = obj["token"] as? String, !token.isEmpty { return token }
        }
        if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !cleaned.isEmpty && !cleaned.hasPrefix("{") {
                return cleaned
            }
        }
        throw GarminAPIError.invalidResponse
    }

    /// Быстрая проверка валидности ключа Garmin Personal API (обмен токена + запрос последних 5 тренировок).
    public static func verifyKey(_ apiKey: String) async throws -> Int {
        let token = try await fetchAccessToken(apiKey: apiKey)
        let sample = try await fetchActivities(token: token, limit: 5)
        return sample.count
    }

    /// Синхронизирует последние `limit` тренировок (с оригинальными .FIT-треками и кругами) + HRV за 30 дней.
    public static func sync(
        apiKey: String,
        repository: PulseLabRepository,
        limit: Int = 40,
        onProgress: @escaping @Sendable (Double, String) -> Void = { _, _ in }
    ) async throws -> GarminSyncReport {
        onProgress(0.05, "Авторизация Garmin Personal API...")
        let token = try await fetchAccessToken(apiKey: apiKey)

        onProgress(0.12, "Загрузка списка тренировок Garmin...")
        let activities = try await fetchActivities(token: token, limit: limit)
        let existingWorkouts = (try? repository.fetchWorkouts(limit: 5_000)) ?? []
        let profile = (try? repository.fetchAthleteProfile()) ?? AthleteProfile()

        var importedCount = 0
        var fitCount = 0

        for (idx, act) in activities.enumerated() {
            let progress = 0.15 + 0.70 * (Double(idx) / Double(max(1, activities.count)))
            onProgress(progress, "Garmin: тренировка \(idx + 1) из \(activities.count)...")

            guard let activityID = extractInt64(act["activityId"]),
                  let startDate = parseGarminDate(act["startTimeGMT"] as? String ?? act["startTimeLocal"] as? String) else {
                continue
            }

            let durationSec = extractDouble(act["duration"]) ?? extractDouble(act["elapsedDuration"]) ?? 0
            guard durationSec >= 30 else { continue }
            let movingSec = extractDouble(act["movingDuration"])
            let distanceM = extractDouble(act["distance"])
            let elevGain = extractDouble(act["elevationGain"])
            let elevLoss = extractDouble(act["elevationLoss"])
            let avgHR = extractDouble(act["averageHR"])
            let maxHR = extractDouble(act["maxHR"])
            let kcal = extractDouble(act["calories"])
            let avgPower = extractDouble(act["avgPower"])
            let gctMs = extractDouble(act["avgGroundContactTime"])
            let vertOscCm: Double? = extractDouble(act["avgVerticalOscillation"]).map { $0 > 30 ? $0 / 10.0 : $0 }
            let strideM: Double? = extractDouble(act["avgStrideLength"]).map { $0 > 10 ? $0 / 100.0 : $0 }

            let typeKey = ((act["activityType"] as? [String: Any])?["typeKey"] as? String)
                ?? (act["activityType"] as? String)
                ?? ""
            let actName = (act["activityName"] as? String) ?? ""
            let sport = mapGarminSport(typeKey: typeKey, name: actName)

            // Дедупликация с существующими записями Apple Health (±120 сек по времени старта)
            let matchedExisting = existingWorkouts.first {
                !$0.isDeleted && abs($0.startDate.timeIntervalSince(startDate)) <= 120.0
            }
            let workoutID = matchedExisting?.id ?? deterministicUUID(garminActivityID: activityID)

            // Скачиваем оригинальный .FIT (внутри .zip) для GPS, посекундного пульса и кругов
            var decoded: FITDecodedActivity?
            if let existingTrack = try? repository.fetchTrack(workoutID: workoutID),
               !existingTrack.gpsPoints.isEmpty && !existingTrack.hrPoints.isEmpty {
                // Трек уже есть
            } else if let fitBytes = try? await downloadActivityFile(token: token, activityID: activityID) {
                let d = FITDecoder.decode(data: fitBytes, workoutID: workoutID, fallbackStartDate: startDate)
                if !d.gpsPoints.isEmpty || !d.hrPoints.isEmpty || !d.lapEvents.isEmpty {
                    decoded = d
                    fitCount += 1
                }
            }

            let workout = Workout(
                id: workoutID,
                sportType: sport,
                startDate: startDate,
                endDate: startDate.addingTimeInterval(durationSec),
                durationSec: durationSec,
                movingDurationSec: movingSec,
                distanceMeters: distanceM,
                elevationGainMeters: elevGain,
                elevationLossMeters: elevLoss,
                avgHeartRate: avgHR,
                maxHeartRate: maxHR,
                activeEnergyKcal: kcal,
                avgRunningPowerWatts: avgPower,
                avgGroundContactTimeMs: gctMs,
                avgVerticalOscillationCm: vertOscCm,
                avgStrideLengthM: strideM,
                sourceApp: "Garmin Connect API",
                updatedAt: Date()
            )
            try repository.upsertWorkout(workout)

            if let d = decoded {
                if !d.gpsPoints.isEmpty || !d.hrPoints.isEmpty {
                    try repository.saveTrack(WorkoutTrack(
                        workoutID: workoutID,
                        gpsPoints: d.gpsPoints,
                        hrPoints: d.hrPoints,
                        updatedAt: Date()
                    ))
                }
                if !d.lapEvents.isEmpty {
                    try repository.replaceWorkoutEvents(workoutID: workoutID, events: d.lapEvents)
                }
            }

            try AnalysisOrchestrator.analyzeWorkout(id: workoutID, repository: repository)

            // Погода Open-Meteo для лыж (по первой GPS-точке или по городу из профиля)
            if sport.isSki, (try? repository.fetchWorkoutWeather(workoutID: workoutID)) == nil {
                let fallback = profile.preferredWeatherLocation.presetCoordinates ?? SkiWeatherLocation.saratov.presetCoordinates
                let lat = decoded?.gpsPoints.first?.latitude ?? fallback?.lat
                let lon = decoded?.gpsPoints.first?.longitude ?? fallback?.lon
                if let lat, let lon,
                   let weather = try? await OpenMeteoWeatherService.fetchWorkoutWeather(
                        workoutID: workoutID, latitude: lat, longitude: lon, date: startDate
                   ) {
                    try? repository.saveWorkoutWeather(weather)
                }
            }

            importedCount += 1
        }

        // Подтягиваем HRV за последние 28 дней (лимит Garmin API – до 28 дней за запрос)
        onProgress(0.88, "Загрузка HRV Garmin (28 дн.)...")
        let bioDays = await syncGarminHRV(token: token, repository: repository, daysBack: 27)

        onProgress(0.95, "Пересчёт формы и метрик...")
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository, through: Date())
        onProgress(1.0, "Garmin синхронизирован: \(importedCount) трен. (\(fitCount) с полным FIT)")

        return GarminSyncReport(
            importedWorkouts: importedCount,
            withFullFIT: fitCount,
            updatedBiometricsDays: bioDays
        )
    }

    // MARK: - Network Helpers

    private static func fetchActivities(token: String, limit: Int) async throws -> [[String: Any]] {
        let pageSize = 50
        var collected: [[String: Any]] = []
        var start = 0

        while collected.count < limit {
            let batchLimit = min(pageSize, limit - collected.count)
            guard let url = URL(string: "\(baseURL)/activitylist-service/activities/search/activities?start=\(start)&limit=\(batchLimit)") else {
                throw GarminAPIError.invalidResponse
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 25

            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else { throw GarminAPIError.requestFailed(code) }

            let page: [[String: Any]]
            if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                page = arr
            } else if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let arr = dict["activities"] as? [[String: Any]] {
                page = arr
            } else {
                page = []
            }

            if page.isEmpty { break }
            collected.append(contentsOf: page)
            if page.count < batchLimit { break }
            start += page.count
        }
        return collected
    }

    private static func downloadActivityFile(token: String, activityID: Int64) async throws -> Data {
        guard let url = URL(string: "\(baseURL)/download-service/files/activity/\(activityID)") else {
            throw GarminAPIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), !data.isEmpty else {
            throw GarminAPIError.requestFailed(code)
        }
        return data
    }

    private static func syncGarminHRV(token: String, repository: PulseLabRepository, daysBack: Int) async -> Int {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -daysBack, to: end) ?? end

        guard let url = URL(string: "\(baseURL)/hrv-service/hrv/daily/\(df.string(from: start))/\(df.string(from: end))") else {
            return 0
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 20

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return 0
        }

        var items: [[String: Any]] = []
        if let arr = json as? [[String: Any]] {
            items = arr
        } else if let dict = json as? [String: Any],
                  let arr = (dict["hrvSummaries"] as? [[String: Any]]) ?? (dict["summaries"] as? [[String: Any]]) {
            items = arr
        }

        var updated = 0
        for item in items {
            guard let dateKey = item["calendarDate"] as? String else { continue }
            let hrvVal = extractDouble(item["lastNightAvg"]) ?? extractDouble(item["weeklyAvg"])
            if let hrvVal, hrvVal > 5 && hrvVal < 300 {
                let bio = DailyBiometrics(dateKey: dateKey, hrvRMSSDMs: hrvVal, updatedAt: Date())
                if (try? repository.upsertDailyBiometrics(bio)) != nil {
                    updated += 1
                }
            }
        }
        return updated
    }

    // MARK: - Mapping & Parsing Helpers

    private static func mapGarminSport(typeKey: String, name: String) -> SportType {
        let k = "\(typeKey) \(name)".lowercased()
        if k.contains("classic") || k.contains("классик") { return .skiClassic }
        if k.contains("skate_ski") || k.contains("cross_country") || k.contains("xc_ski") || k.contains("ski") || k.contains("лыж") || k.contains("nordic") {
            return .skiSkate
        }
        if k.contains("open_water") { return .swimOpenWater }
        if k.contains("swim") { return .swimPool }
        if k.contains("run") || k.contains("trail") || k.contains("бег") { return .running }
        if k.contains("walk") || k.contains("hik") || k.contains("ходьб") { return .walking }
        if k.contains("cycl") || k.contains("bik") || k.contains("вел") { return .cycling }
        if k.contains("strength") || k.contains("gym") || k.contains("силов") { return .strength }
        return .other
    }

    private static func parseGarminDate(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: str) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: str) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.date(from: str)
    }

    private static func extractDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func extractInt64(_ any: Any?) -> Int64? {
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let n = any as? NSNumber { return n.int64Value }
        return nil
    }

    private static func deterministicUUID(garminActivityID: Int64) -> UUID {
        let hex = String(format: "6A726D6E-0000-4000-8000-%012llX", UInt64(bitPattern: garminActivityID) & 0xFFFFFFFFFFFF)
        return UUID(uuidString: hex) ?? UUID()
    }
}
