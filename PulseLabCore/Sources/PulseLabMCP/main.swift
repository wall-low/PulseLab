import Foundation
import PulseLabCore

/// Локальный read-only MCP-сервер (Model Context Protocol, JSON-RPC 2.0 over stdio) для PulseLab на Mac.
/// Позволяет подключать существующие AI-подписки (Claude Desktop, Antigravity, Cursor) к реальной SQLite-базе PulseLab.
@main
struct PulseLabMCPServer {
    static func main() {
        let dbPath = resolveDatabasePath()
        guard let repo = try? PulseLabRepository(path: dbPath, readOnly: true) else {
            fputs("PulseLab MCP: database not found at \(dbPath)\n", stderr)
            exit(1)
        }

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let id = json["id"]
            let method = json["method"] as? String ?? ""
            let params = json["params"] as? [String: Any] ?? [:]

            if method == "notifications/initialized" {
                continue
            }

            let response: [String: Any]
            switch method {
            case "initialize":
                response = makeResult(id: id, result: [
                    "protocolVersion": "2024-11-05",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "pulselab-mcp", "version": "1.0.0"]
                ])
            case "tools/list":
                response = makeResult(id: id, result: ["tools": toolDefinitions()])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let args = params["arguments"] as? [String: Any] ?? [:]
                let text = handleToolCall(name: name, args: args, repo: repo)
                response = makeResult(id: id, result: [
                    "content": [["type": "text", "text": text]]
                ])
            default:
                response = makeError(id: id, code: -32601, message: "Method not found: \(method)")
            }

            if id != nil, let outData = try? JSONSerialization.data(withJSONObject: response),
               let outStr = String(data: outData, encoding: .utf8) {
                print(outStr)
                fflush(stdout)
            }
        }
    }

    private static func resolveDatabasePath() -> String {
        if let envPath = ProcessInfo.processInfo.environment["PULSELAB_DB_PATH"], !envPath.isEmpty {
            return envPath
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("PulseLab/pulselab.sqlite").path
    }

    private static func makeResult(id: Any?, result: Any) -> [String: Any] {
        var dict: [String: Any] = ["jsonrpc": "2.0", "result": result]
        if let id { dict["id"] = id }
        return dict
    }

    private static func makeError(id: Any?, code: Int, message: String) -> [String: Any] {
        var dict: [String: Any] = ["jsonrpc": "2.0", "error": ["code": code, "message": message]]
        if let id { dict["id"] = id }
        return dict
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "get_workouts",
                "description": "Получить список тренировок PulseLab с фильтрацией по виду спорта и датам.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "sport": ["type": "string", "description": "ski_skate, ski_classic, swim_pool, swim_open_water, running, strength"],
                        "days": ["type": "integer", "description": "За сколько последних дней вернуть тренировки (по умолчанию 30)"],
                        "limit": ["type": "integer", "description": "Максимум записей (по умолчанию 30)"]
                    ]
                ]
            ],
            [
                "name": "analyze_ski_session",
                "description": "Подробный анализ лыжной тренировки: SEI, подъёмы/равнины/спуски, сплиты по км, drift.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["workout_id": ["type": "string"]],
                    "required": ["workout_id"]
                ]
            ],
            [
                "name": "analyze_swimming_session",
                "description": "Подробный анализ плавания: SWOLF, темп на 100м, частота гребков, усталость, отрезки.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["workout_id": ["type": "string"]],
                    "required": ["workout_id"]
                ]
            ],
            [
                "name": "get_training_load",
                "description": "История тренировочной нагрузки: TRIMP, ATL (усталость), CTL (форма), TSB (свежесть), Recovery Score.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["days": ["type": "integer", "description": "Количество дней (по умолчанию 45)"]]
                ]
            ],
            [
                "name": "get_biometrics_history",
                "description": "История восстановления из Apple Health: HRV (RMSSD/SDNN), пульс покоя, сон, температура запястья, дыхание, VO2 Max.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["days": ["type": "integer", "description": "Количество дней (по умолчанию 30)"]]
                ]
            ],
            [
                "name": "get_ecg_recordings",
                "description": "Записи ЭКГ Apple Watch (Lead I): дата, классификация, средний пульс, R-R интервалы (RMSSD/SDNN/нерегулярные удары) и готовый спортивный контекст.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["limit": ["type": "integer", "description": "Количество записей (по умолчанию 10)"]]
                ]
            ],
            [
                "name": "compare_periods",
                "description": "Сравнить два периода тренировок (например, последние 14 дней vs предыдущие 14 дней).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "sport": ["type": "string"],
                        "period_days": ["type": "integer", "description": "Длина каждого периода в днях (по умолчанию 14)"]
                    ]
                ]
            ]
        ]
    }

    private static func handleToolCall(name: String, args: [String: Any], repo: PulseLabRepository) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        do {
            switch name {
            case "get_workouts":
                let sport = (args["sport"] as? String).flatMap(SportType.init(rawValue:))
                let days = args["days"] as? Int ?? 30
                let limit = args["limit"] as? Int ?? 30
                let from = Calendar.current.date(byAdding: .day, value: -days, to: Date())
                let workouts = try repo.fetchWorkouts(sport: sport, from: from, limit: limit)
                return String(data: try encoder.encode(workouts), encoding: .utf8) ?? "[]"

            case "analyze_ski_session":
                guard let idStr = args["workout_id"] as? String, let id = UUID(uuidString: idStr) else {
                    return "Invalid workout_id"
                }
                let workout = try repo.fetchWorkout(id: id)
                let metrics = try repo.fetchSkiMetrics(workoutID: id)
                let segments = try repo.fetchSegments(workoutID: id)
                let weather = try repo.fetchWorkoutWeather(workoutID: id)
                struct Payload: Encodable { let workout: Workout?; let metrics: SkiMetrics?; let segments: [WorkoutSegment]; let weather: WorkoutWeather? }
                return String(data: try encoder.encode(Payload(workout: workout, metrics: metrics, segments: segments, weather: weather)), encoding: .utf8) ?? "{}"

            case "analyze_swimming_session":
                guard let idStr = args["workout_id"] as? String, let id = UUID(uuidString: idStr) else {
                    return "Invalid workout_id"
                }
                let workout = try repo.fetchWorkout(id: id)
                let metrics = try repo.fetchSwimMetrics(workoutID: id)
                let laps = try repo.fetchSwimLaps(workoutID: id)
                struct Payload: Encodable { let workout: Workout?; let metrics: SwimMetrics?; let laps: [SwimLap] }
                return String(data: try encoder.encode(Payload(workout: workout, metrics: metrics, laps: laps)), encoding: .utf8) ?? "{}"

            case "get_training_load":
                let days = args["days"] as? Int ?? 45
                let items = try repo.fetchDailyPerformance(limitDays: days)
                return String(data: try encoder.encode(items), encoding: .utf8) ?? "[]"

            case "get_biometrics_history":
                let days = args["days"] as? Int ?? 30
                let items = try repo.fetchDailyBiometrics(limitDays: days)
                return String(data: try encoder.encode(items), encoding: .utf8) ?? "[]"

            case "get_ecg_recordings":
                let limit = args["limit"] as? Int ?? 10
                let items = try repo.fetchECGRecordings(limit: limit, includeVoltage: false)
                return String(data: try encoder.encode(items), encoding: .utf8) ?? "[]"

            case "compare_periods":
                let sport = (args["sport"] as? String).flatMap(SportType.init(rawValue:))
                let len = args["period_days"] as? Int ?? 14
                let now = Date()
                let mid = Calendar.current.date(byAdding: .day, value: -len, to: now)!
                let start = Calendar.current.date(byAdding: .day, value: -len * 2, to: now)!
                let cmp = try AnalysisOrchestrator.comparePeriods(
                    repository: repo,
                    sport: sport,
                    labelA: "Предыдущие \(len) дн.",
                    rangeA: start...mid,
                    labelB: "Последние \(len) дн.",
                    rangeB: mid...now
                )
                return String(data: try encoder.encode(cmp), encoding: .utf8) ?? "{}"

            default:
                return "Unknown tool: \(name)"
            }
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }
}
