import Foundation

/// Главный репозиторий PulseLab поверх SQLite.
/// Поддерживает неразрушающий upsert по UUID (без потери правок пользователя и Watch-метаданных),
/// независимое версионирование треков/событий и двустороннюю дельта-синхронизацию.
public final class PulseLabRepository: Sendable {
    public let db: SQLiteDatabase

    public init(database: SQLiteDatabase, runMigrations: Bool = true) throws {
        self.db = database
        if runMigrations {
            try DatabaseMigrations.migrate(database)
        }
    }

    public convenience init(path: String, readOnly: Bool = false) throws {
        let database = try SQLiteDatabase(path: path, readOnly: readOnly)
        try self.init(database: database, runMigrations: !readOnly)
    }

    // MARK: - Workouts

    /// Неразрушающий upsert: nil-поля нового импорта не затирают существующие данные;
    /// пользовательские поля (snow_condition, notes, rpe, temperature_c, sport_type) защищены через user_updated_at.
    public func upsertWorkout(_ workout: Workout) throws {
        let sql = """
            INSERT INTO workouts (
                id, sport_type, start_date, end_date, duration_sec, moving_duration_sec,
                distance_m, elevation_gain_m, elevation_loss_m, avg_hr, max_hr,
                active_energy_kcal, trimp, include_in_load, rpe, rpe_is_estimated,
                hrr_1min, run_power_w, run_gct_ms, run_vert_osc_cm, run_stride_m,
                snow_condition, temperature_c,
                pool_length_m, notes, source_app, calc_version, updated_at, user_updated_at, is_deleted
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                sport_type = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.sport_type
                    WHEN workouts.user_updated_at IS NOT NULL THEN workouts.sport_type
                    ELSE excluded.sport_type
                END,
                start_date = excluded.start_date,
                end_date = excluded.end_date,
                duration_sec = excluded.duration_sec,
                moving_duration_sec = COALESCE(excluded.moving_duration_sec, workouts.moving_duration_sec),
                distance_m = COALESCE(excluded.distance_m, workouts.distance_m),
                elevation_gain_m = COALESCE(excluded.elevation_gain_m, workouts.elevation_gain_m),
                elevation_loss_m = COALESCE(excluded.elevation_loss_m, workouts.elevation_loss_m),
                avg_hr = COALESCE(excluded.avg_hr, workouts.avg_hr),
                max_hr = COALESCE(excluded.max_hr, workouts.max_hr),
                active_energy_kcal = COALESCE(excluded.active_energy_kcal, workouts.active_energy_kcal),
                trimp = COALESCE(excluded.trimp, workouts.trimp),
                include_in_load = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.include_in_load
                    ELSE COALESCE(workouts.include_in_load, excluded.include_in_load)
                END,
                rpe = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.rpe
                    WHEN excluded.rpe IS NOT NULL AND COALESCE(excluded.rpe_is_estimated, 0) = 0 THEN excluded.rpe
                    ELSE COALESCE(workouts.rpe, excluded.rpe)
                END,
                rpe_is_estimated = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN COALESCE(excluded.rpe_is_estimated, 0)
                    WHEN excluded.rpe IS NOT NULL AND COALESCE(excluded.rpe_is_estimated, 0) = 0 THEN 0
                    ELSE COALESCE(workouts.rpe_is_estimated, excluded.rpe_is_estimated)
                END,
                hrr_1min = COALESCE(excluded.hrr_1min, workouts.hrr_1min),
                run_power_w = COALESCE(excluded.run_power_w, workouts.run_power_w),
                run_gct_ms = COALESCE(excluded.run_gct_ms, workouts.run_gct_ms),
                run_vert_osc_cm = COALESCE(excluded.run_vert_osc_cm, workouts.run_vert_osc_cm),
                run_stride_m = COALESCE(excluded.run_stride_m, workouts.run_stride_m),
                snow_condition = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.snow_condition
                    ELSE COALESCE(workouts.snow_condition, excluded.snow_condition)
                END,
                temperature_c = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.temperature_c
                    ELSE COALESCE(workouts.temperature_c, excluded.temperature_c)
                END,
                pool_length_m = COALESCE(excluded.pool_length_m, workouts.pool_length_m),
                notes = CASE
                    WHEN excluded.user_updated_at IS NOT NULL AND (workouts.user_updated_at IS NULL OR excluded.user_updated_at >= workouts.user_updated_at)
                    THEN excluded.notes
                    ELSE COALESCE(workouts.notes, excluded.notes)
                END,
                source_app = excluded.source_app,
                calc_version = COALESCE(excluded.calc_version, workouts.calc_version),
                updated_at = MAX(workouts.updated_at, excluded.updated_at),
                user_updated_at = CASE
                    WHEN excluded.user_updated_at IS NULL THEN workouts.user_updated_at
                    WHEN workouts.user_updated_at IS NULL THEN excluded.user_updated_at
                    ELSE MAX(workouts.user_updated_at, excluded.user_updated_at)
                END,
                is_deleted = CASE
                    WHEN excluded.updated_at >= workouts.updated_at THEN excluded.is_deleted
                    ELSE workouts.is_deleted
                END;
        """
        try db.run(sql, bindings: [
            .text(workout.id.uuidString),
            .text(workout.sportType.rawValue),
            .date(workout.startDate),
            .date(workout.endDate),
            .real(workout.durationSec),
            .optionalReal(workout.movingDurationSec),
            .optionalReal(workout.distanceMeters),
            .optionalReal(workout.elevationGainMeters),
            .optionalReal(workout.elevationLossMeters),
            .optionalReal(workout.avgHeartRate),
            .optionalReal(workout.maxHeartRate),
            .optionalReal(workout.activeEnergyKcal),
            .optionalReal(workout.trimp),
            workout.includeInTrainingLoad.map { .bool($0) } ?? .null,
            .optionalInt(workout.rpe),
            workout.rpeIsEstimated.map { .bool($0) } ?? .null,
            .optionalReal(workout.heartRateRecovery1Min),
            .optionalReal(workout.avgRunningPowerWatts),
            .optionalReal(workout.avgGroundContactTimeMs),
            .optionalReal(workout.avgVerticalOscillationCm),
            .optionalReal(workout.avgStrideLengthM),
            .optionalText(workout.snowCondition?.rawValue),
            .optionalReal(workout.temperatureCelsius),
            .optionalReal(workout.poolLengthMeters),
            .optionalText(workout.notes),
            .text(workout.sourceApp),
            .optionalText(workout.calcVersion),
            .date(workout.updatedAt),
            workout.userUpdatedAt.map { .date($0) } ?? .null,
            .bool(workout.isDeleted)
        ])
    }

    public func fetchWorkout(id: UUID) throws -> Workout? {
        let rows = try db.query("SELECT * FROM workouts WHERE id = ? LIMIT 1;", bindings: [.text(id.uuidString)])
        return rows.first.flatMap(mapWorkout)
    }

    /// Удаляет все демо-тренировки ("PulseLab Demo"), чтобы они не смешивались с реальными данными с iPhone.
    @discardableResult
    public func purgeDemoWorkouts() throws -> Int {
        try db.transaction {
            let deleted = try db.run("DELETE FROM workouts WHERE source_app = 'PulseLab Demo';")
            if deleted > 0 {
                try db.run("DELETE FROM daily_performance;")
            }
            return deleted
        }
    }

    /// Полная очистка локальной базы (для чистого импорта на Mac).
    public func clearAllData() throws {
        try db.transaction {
            try db.run("DELETE FROM workouts;")
            try db.run("DELETE FROM watch_workout_annotations;")
            try db.run("DELETE FROM daily_biometrics;")
            try db.run("DELETE FROM daily_performance;")
        }
    }

    public func fetchWorkouts(
        sport: SportType? = nil,
        from: Date? = nil,
        to: Date? = nil,
        includeDeleted: Bool = false,
        limit: Int = 200
    ) throws -> [Workout] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []

        if !includeDeleted {
            clauses.append("is_deleted = 0")
        }
        if let sport {
            clauses.append("sport_type = ?")
            bindings.append(.text(sport.rawValue))
        }
        if let from {
            clauses.append("start_date >= ?")
            bindings.append(.date(from))
        }
        if let to {
            clauses.append("start_date <= ?")
            bindings.append(.date(to))
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        bindings.append(.integer(Int64(limit)))
        let rows = try db.query(
            "SELECT * FROM workouts \(whereSQL) ORDER BY start_date DESC LIMIT ?;",
            bindings: bindings
        )
        return rows.compactMap(mapWorkout)
    }

    // MARK: - Tracks (non-destructive per-channel merge)

    /// Сохраняет только присутствующие каналы (GPS / HR / motionSummaryJSON), не затирая остальные NULL-ом.
    public func saveTrack(_ track: WorkoutTrack) throws {
        let gpsBlob: SQLiteValue = track.gpsPoints.isEmpty
            ? .null
            : .blob(try TrackCompression.compress(track.gpsPoints))
        let hrBlob: SQLiteValue = track.hrPoints.isEmpty
            ? .null
            : .blob(try TrackCompression.compress(track.hrPoints))

        let sql = """
            INSERT INTO workout_tracks (workout_id, gps_points_lzfse, hr_points_lzfse, motion_summary_json, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(workout_id) DO UPDATE SET
                gps_points_lzfse = COALESCE(excluded.gps_points_lzfse, workout_tracks.gps_points_lzfse),
                hr_points_lzfse = COALESCE(excluded.hr_points_lzfse, workout_tracks.hr_points_lzfse),
                motion_summary_json = COALESCE(excluded.motion_summary_json, workout_tracks.motion_summary_json),
                updated_at = MAX(workout_tracks.updated_at, excluded.updated_at);
        """
        try db.run(sql, bindings: [
            .text(track.workoutID.uuidString),
            gpsBlob,
            hrBlob,
            .optionalText(track.motionSummaryJSON),
            .date(track.updatedAt)
        ])
    }

    public func fetchTrack(workoutID: UUID) throws -> WorkoutTrack? {
        let rows = try db.query(
            "SELECT * FROM workout_tracks WHERE workout_id = ? LIMIT 1;",
            bindings: [.text(workoutID.uuidString)]
        )
        guard let row = rows.first else { return nil }
        return try mapTrack(row, fallbackWorkoutID: workoutID)
    }

    // MARK: - Workout Events (Pauses, Laps, Segments)

    public func replaceWorkoutEvents(workoutID: UUID, events: [WorkoutEvent]) throws {
        try db.transaction {
            try db.run("DELETE FROM workout_events WHERE workout_id = ?;", bindings: [.text(workoutID.uuidString)])
            let sql = """
                INSERT INTO workout_events (id, workout_id, event_type, start_offset_sec, end_offset_sec)
                VALUES (?, ?, ?, ?, ?);
            """
            for ev in events {
                try db.run(sql, bindings: [
                    .text(ev.id.uuidString),
                    .text(workoutID.uuidString),
                    .text(ev.eventType.rawValue),
                    .real(ev.startOffsetSec),
                    .real(ev.endOffsetSec)
                ])
            }
        }
    }

    public func fetchWorkoutEvents(workoutID: UUID) throws -> [WorkoutEvent] {
        let rows = try db.query(
            "SELECT * FROM workout_events WHERE workout_id = ? ORDER BY start_offset_sec ASC;",
            bindings: [.text(workoutID.uuidString)]
        )
        return rows.compactMap { row in
            guard
                let id = row.uuid("id"),
                let wID = row.uuid("workout_id"),
                let raw = row.string("event_type"),
                let type = WorkoutEventType(rawValue: raw)
            else { return nil }
            return WorkoutEvent(
                id: id,
                workoutID: wID,
                eventType: type,
                startOffsetSec: row.double("start_offset_sec") ?? 0,
                endOffsetSec: row.double("end_offset_sec") ?? 0
            )
        }
    }

    // MARK: - Watch Workout Annotations (staging table without FK constraint)

    public func upsertWatchAnnotation(_ annotation: WatchWorkoutAnnotation) throws {
        let sql = """
            INSERT INTO watch_workout_annotations (workout_id, sport_type, snow_condition, motion_summary_json, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(workout_id) DO UPDATE SET
                sport_type = COALESCE(excluded.sport_type, watch_workout_annotations.sport_type),
                snow_condition = COALESCE(excluded.snow_condition, watch_workout_annotations.snow_condition),
                motion_summary_json = COALESCE(excluded.motion_summary_json, watch_workout_annotations.motion_summary_json),
                updated_at = MAX(watch_workout_annotations.updated_at, excluded.updated_at);
        """
        try db.run(sql, bindings: [
            .text(annotation.workoutID.uuidString),
            .optionalText(annotation.sportType?.rawValue),
            .optionalText(annotation.snowCondition?.rawValue),
            .optionalText(annotation.motionSummaryJSON),
            .date(annotation.updatedAt)
        ])
    }

    public func fetchWatchAnnotation(workoutID: UUID) throws -> WatchWorkoutAnnotation? {
        let rows = try db.query(
            "SELECT * FROM watch_workout_annotations WHERE workout_id = ? LIMIT 1;",
            bindings: [.text(workoutID.uuidString)]
        )
        return rows.first.flatMap(mapWatchAnnotation)
    }

    // MARK: - Workout Weather

    public func saveWorkoutWeather(_ weather: WorkoutWeather) throws {
        let json = String(data: try JSONEncoder().encode(weather), encoding: .utf8) ?? "{}"
        let sql = """
            INSERT INTO workout_weather (workout_id, weather_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(workout_id) DO UPDATE SET
                weather_json = excluded.weather_json,
                updated_at = excluded.updated_at
            WHERE excluded.updated_at >= workout_weather.updated_at;
        """
        try db.run(sql, bindings: [
            .text(weather.workoutID.uuidString),
            .text(json),
            .date(weather.fetchedAt)
        ])
    }

    public func fetchWorkoutWeather(workoutID: UUID) throws -> WorkoutWeather? {
        let rows = try db.query(
            "SELECT weather_json FROM workout_weather WHERE workout_id = ? LIMIT 1;",
            bindings: [.text(workoutID.uuidString)]
        )
        guard let json = rows.first?.string("weather_json"), let data = json.data(using: .utf8) else {
            return nil
        }
        return try JSONDecoder().decode(WorkoutWeather.self, from: data)
    }

    public func fetchAllWorkoutWeather() throws -> [UUID: WorkoutWeather] {
        let rows = try db.query("SELECT weather_json FROM workout_weather;")
        var dict: [UUID: WorkoutWeather] = [:]
        for row in rows {
            if let json = row.string("weather_json"),
               let data = json.data(using: .utf8),
               let weather = try? JSONDecoder().decode(WorkoutWeather.self, from: data) {
                dict[weather.workoutID] = weather
            }
        }
        return dict
    }

    // MARK: - Ski Segments & Metrics

    public func clearSkiDerivedData(workoutID: UUID) throws {
        try db.transaction {
            try db.run("DELETE FROM workout_segments WHERE workout_id = ?;", bindings: [.text(workoutID.uuidString)])
            try db.run("DELETE FROM ski_metrics WHERE workout_id = ?;", bindings: [.text(workoutID.uuidString)])
        }
    }

    public func replaceSegments(workoutID: UUID, segments: [WorkoutSegment]) throws {
        try db.transaction {
            try db.run("DELETE FROM workout_segments WHERE workout_id = ?;", bindings: [.text(workoutID.uuidString)])
            let sql = """
                INSERT INTO workout_segments (
                    id, workout_id, seq_index, terrain_type, start_offset_sec, end_offset_sec,
                    distance_m, duration_sec, elevation_gain_m, elevation_loss_m,
                    avg_grade_pct, avg_speed_mps, avg_hr, sei
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            for seg in segments {
                try db.run(sql, bindings: [
                    .text(seg.id.uuidString),
                    .text(workoutID.uuidString),
                    .integer(Int64(seg.seqIndex)),
                    .text(seg.terrainType.rawValue),
                    .real(seg.startOffsetSec),
                    .real(seg.endOffsetSec),
                    .real(seg.distanceMeters),
                    .real(seg.durationSec),
                    .real(seg.elevationGainMeters),
                    .real(seg.elevationLossMeters),
                    .real(seg.avgGradePercent),
                    .real(seg.avgSpeedMps),
                    .optionalReal(seg.avgHeartRate),
                    .optionalReal(seg.sei)
                ])
            }
        }
    }

    public func fetchSegments(workoutID: UUID) throws -> [WorkoutSegment] {
        let rows = try db.query(
            "SELECT * FROM workout_segments WHERE workout_id = ? ORDER BY seq_index ASC;",
            bindings: [.text(workoutID.uuidString)]
        )
        return rows.compactMap { row in
            guard
                let id = row.uuid("id"),
                let wID = row.uuid("workout_id"),
                let seq = row.int("seq_index"),
                let terrainRaw = row.string("terrain_type"),
                let terrain = TerrainType(rawValue: terrainRaw)
            else { return nil }
            return WorkoutSegment(
                id: id,
                workoutID: wID,
                seqIndex: seq,
                terrainType: terrain,
                startOffsetSec: row.double("start_offset_sec") ?? 0,
                endOffsetSec: row.double("end_offset_sec") ?? 0,
                distanceMeters: row.double("distance_m") ?? 0,
                durationSec: row.double("duration_sec") ?? 0,
                elevationGainMeters: row.double("elevation_gain_m") ?? 0,
                elevationLossMeters: row.double("elevation_loss_m") ?? 0,
                avgGradePercent: row.double("avg_grade_pct") ?? 0,
                avgSpeedMps: row.double("avg_speed_mps") ?? 0,
                avgHeartRate: row.double("avg_hr"),
                sei: row.double("sei")
            )
        }
    }

    public func saveSkiMetrics(_ metrics: SkiMetrics) throws {
        let json = String(data: try JSONEncoder().encode(metrics), encoding: .utf8) ?? "{}"
        let sql = """
            INSERT INTO ski_metrics (workout_id, metrics_json, calc_version, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(workout_id) DO UPDATE SET
                metrics_json = excluded.metrics_json,
                calc_version = excluded.calc_version,
                updated_at = excluded.updated_at;
        """
        try db.run(sql, bindings: [
            .text(metrics.workoutID.uuidString),
            .text(json),
            .text(metrics.calcVersion),
            .date(Date())
        ])
    }

    public func fetchSkiMetrics(workoutID: UUID) throws -> SkiMetrics? {
        let rows = try db.query(
            "SELECT metrics_json FROM ski_metrics WHERE workout_id = ? LIMIT 1;",
            bindings: [.text(workoutID.uuidString)]
        )
        guard let json = rows.first?.string("metrics_json"), let data = json.data(using: .utf8) else {
            return nil
        }
        return try JSONDecoder().decode(SkiMetrics.self, from: data)
    }

    // MARK: - Swim Laps & Metrics

    public func replaceSwimLaps(workoutID: UUID, laps: [SwimLap]) throws {
        try db.transaction {
            try db.run("DELETE FROM swim_laps WHERE workout_id = ?;", bindings: [.text(workoutID.uuidString)])
            let sql = """
                INSERT INTO swim_laps (
                    id, workout_id, lap_index, start_offset_sec, distance_m, duration_sec,
                    rest_after_sec, stroke_count, stroke_style, swolf, avg_hr
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            for lap in laps {
                try db.run(sql, bindings: [
                    .text(lap.id.uuidString),
                    .text(workoutID.uuidString),
                    .integer(Int64(lap.lapIndex)),
                    .real(lap.startOffsetSec),
                    .real(lap.distanceMeters),
                    .real(lap.durationSec),
                    .real(lap.restAfterSec),
                    .optionalInt(lap.strokeCount),
                    .text(lap.strokeStyle.rawValue),
                    .optionalReal(lap.swolf),
                    .optionalReal(lap.avgHeartRate)
                ])
            }
        }
    }

    public func fetchSwimLaps(workoutID: UUID) throws -> [SwimLap] {
        let rows = try db.query(
            "SELECT * FROM swim_laps WHERE workout_id = ? ORDER BY lap_index ASC;",
            bindings: [.text(workoutID.uuidString)]
        )
        return rows.compactMap { row in
            guard
                let id = row.uuid("id"),
                let wID = row.uuid("workout_id"),
                let idx = row.int("lap_index"),
                let styleRaw = row.string("stroke_style")
            else { return nil }
            return SwimLap(
                id: id,
                workoutID: wID,
                lapIndex: idx,
                startOffsetSec: row.double("start_offset_sec") ?? 0,
                distanceMeters: row.double("distance_m") ?? 0,
                durationSec: row.double("duration_sec") ?? 0,
                restAfterSec: row.double("rest_after_sec") ?? 0,
                strokeCount: row.int("stroke_count"),
                strokeStyle: SwimStrokeStyle(rawValue: styleRaw) ?? .unknown,
                swolf: row.double("swolf"),
                avgHeartRate: row.double("avg_hr")
            )
        }
    }

    public func saveSwimMetrics(_ metrics: SwimMetrics) throws {
        let json = String(data: try JSONEncoder().encode(metrics), encoding: .utf8) ?? "{}"
        let sql = """
            INSERT INTO swim_metrics (workout_id, metrics_json, calc_version, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(workout_id) DO UPDATE SET
                metrics_json = excluded.metrics_json,
                calc_version = excluded.calc_version,
                updated_at = excluded.updated_at;
        """
        try db.run(sql, bindings: [
            .text(metrics.workoutID.uuidString),
            .text(json),
            .text(metrics.calcVersion),
            .date(Date())
        ])
    }

    public func fetchSwimMetrics(workoutID: UUID) throws -> SwimMetrics? {
        let rows = try db.query(
            "SELECT metrics_json FROM swim_metrics WHERE workout_id = ? LIMIT 1;",
            bindings: [.text(workoutID.uuidString)]
        )
        guard let json = rows.first?.string("metrics_json"), let data = json.data(using: .utf8) else {
            return nil
        }
        return try JSONDecoder().decode(SwimMetrics.self, from: data)
    }

    // MARK: - Daily Biometrics & Performance

    public func upsertDailyBiometrics(_ bio: DailyBiometrics) throws {
        let sql = """
            INSERT INTO daily_biometrics (
                date_key, rhr_bpm, hrv_sdnn_ms, hrv_rmssd_ms, sleep_total_min, sleep_deep_min,
                sleep_rem_min, sleep_core_min, respiratory_rate, vo2max, wrist_temp_delta, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(date_key) DO UPDATE SET
                rhr_bpm = COALESCE(excluded.rhr_bpm, daily_biometrics.rhr_bpm),
                hrv_sdnn_ms = COALESCE(excluded.hrv_sdnn_ms, daily_biometrics.hrv_sdnn_ms),
                hrv_rmssd_ms = COALESCE(excluded.hrv_rmssd_ms, daily_biometrics.hrv_rmssd_ms),
                sleep_total_min = COALESCE(excluded.sleep_total_min, daily_biometrics.sleep_total_min),
                sleep_deep_min = COALESCE(excluded.sleep_deep_min, daily_biometrics.sleep_deep_min),
                sleep_rem_min = COALESCE(excluded.sleep_rem_min, daily_biometrics.sleep_rem_min),
                sleep_core_min = COALESCE(excluded.sleep_core_min, daily_biometrics.sleep_core_min),
                respiratory_rate = COALESCE(excluded.respiratory_rate, daily_biometrics.respiratory_rate),
                vo2max = COALESCE(excluded.vo2max, daily_biometrics.vo2max),
                wrist_temp_delta = COALESCE(excluded.wrist_temp_delta, daily_biometrics.wrist_temp_delta),
                updated_at = MAX(daily_biometrics.updated_at, excluded.updated_at);
        """
        try db.run(sql, bindings: [
            .text(bio.dateKey),
            .optionalReal(bio.restingHeartRateBpm),
            .optionalReal(bio.hrvSDNNMs),
            .optionalReal(bio.hrvRMSSDMs),
            .optionalReal(bio.sleepTotalMinutes),
            .optionalReal(bio.sleepDeepMinutes),
            .optionalReal(bio.sleepREMMinutes),
            .optionalReal(bio.sleepCoreMinutes),
            .optionalReal(bio.respiratoryRate),
            .optionalReal(bio.vo2Max),
            .optionalReal(bio.wristTempDeltaC),
            .date(bio.updatedAt)
        ])
    }

    public func fetchDailyBiometrics(limitDays: Int = 90) throws -> [DailyBiometrics] {
        let rows = try db.query(
            "SELECT * FROM daily_biometrics ORDER BY date_key DESC LIMIT ?;",
            bindings: [.integer(Int64(limitDays))]
        )
        return rows.compactMap { row in
            guard let dateKey = row.string("date_key") else { return nil }
            return DailyBiometrics(
                dateKey: dateKey,
                restingHeartRateBpm: row.double("rhr_bpm"),
                hrvSDNNMs: row.double("hrv_sdnn_ms"),
                hrvRMSSDMs: row.double("hrv_rmssd_ms"),
                sleepTotalMinutes: row.double("sleep_total_min"),
                sleepDeepMinutes: row.double("sleep_deep_min"),
                sleepREMMinutes: row.double("sleep_rem_min"),
                sleepCoreMinutes: row.double("sleep_core_min"),
                respiratoryRate: row.double("respiratory_rate"),
                vo2Max: row.double("vo2max"),
                wristTempDeltaC: row.double("wrist_temp_delta"),
                updatedAt: row.date("updated_at") ?? Date()
            )
        }
    }

    // MARK: - ECG Recordings (Apple Watch Lead I)

    public func upsertECGRecording(_ ecg: ECGRecording) throws {
        let symptomsJSON = String(data: try JSONEncoder().encode(ecg.symptoms), encoding: .utf8)
        let rrJSON = try ecg.rrSummary.flatMap { String(data: try JSONEncoder().encode($0), encoding: .utf8) }
        let compressedVoltage: Data? = ecg.voltageMicrovolts.isEmpty ? nil : try TrackCompression.compress(ecg.voltageMicrovolts)

        let sql = """
            INSERT INTO ecg_recordings (
                id, start_date, duration_sec, classification, avg_hr, sampling_hz,
                symptoms_json, voltage_lzfse, rr_summary_json, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                classification = excluded.classification,
                avg_hr = COALESCE(excluded.avg_hr, ecg_recordings.avg_hr),
                symptoms_json = COALESCE(excluded.symptoms_json, ecg_recordings.symptoms_json),
                voltage_lzfse = COALESCE(excluded.voltage_lzfse, ecg_recordings.voltage_lzfse),
                rr_summary_json = COALESCE(excluded.rr_summary_json, ecg_recordings.rr_summary_json),
                updated_at = MAX(ecg_recordings.updated_at, excluded.updated_at);
        """
        try db.run(sql, bindings: [
            .text(ecg.id.uuidString),
            .date(ecg.startDate),
            .real(ecg.durationSec),
            .text(ecg.classification),
            .optionalReal(ecg.avgHeartRateBpm),
            .real(ecg.samplingFrequencyHz),
            .optionalText(symptomsJSON),
            compressedVoltage.map { .blob($0) } ?? .null,
            .optionalText(rrJSON),
            .date(ecg.updatedAt)
        ])
    }

    public func fetchECGRecordings(limit: Int = 50, includeVoltage: Bool = false) throws -> [ECGRecording] {
        let sql = includeVoltage
            ? "SELECT * FROM ecg_recordings ORDER BY start_date DESC LIMIT ?;"
            : "SELECT id, start_date, duration_sec, classification, avg_hr, sampling_hz, symptoms_json, NULL AS voltage_lzfse, rr_summary_json, updated_at FROM ecg_recordings ORDER BY start_date DESC LIMIT ?;"
        let rows = try db.query(sql, bindings: [.integer(Int64(limit))])
        return rows.compactMap { mapECG($0, includeVoltage: includeVoltage) }
    }

    public func fetchECGRecording(id: UUID) throws -> ECGRecording? {
        let rows = try db.query(
            "SELECT * FROM ecg_recordings WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        return rows.first.flatMap { mapECG($0, includeVoltage: true) }
    }

    private func mapECG(_ row: SQLiteRow, includeVoltage: Bool) -> ECGRecording? {
        guard let id = row.uuid("id"),
              let startDate = row.date("start_date"),
              let classification = row.string("classification") else { return nil }
        let symptoms: [String] = row.string("symptoms_json")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let rr: ECGRRSummary? = row.string("rr_summary_json")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(ECGRRSummary.self, from: $0) }
        var voltages: [Float] = []
        if includeVoltage, let blob = row.data("voltage_lzfse") {
            voltages = (try? TrackCompression.decompress([Float].self, from: blob)) ?? []
        }
        return ECGRecording(
            id: id,
            startDate: startDate,
            durationSec: row.double("duration_sec") ?? 30.0,
            classification: classification,
            avgHeartRateBpm: row.double("avg_hr"),
            samplingFrequencyHz: row.double("sampling_hz") ?? 512.0,
            symptoms: symptoms,
            voltageMicrovolts: voltages,
            rrSummary: rr,
            updatedAt: row.date("updated_at") ?? startDate
        )
    }

    public func upsertDailyPerformance(_ items: [DailyPerformance]) throws {
        try db.transaction {
            let sql = """
                INSERT INTO daily_performance (
                    date_key, daily_trimp, atl, ctl, tsb, recovery_score,
                    readiness_score, recovery_drivers_json, calc_version
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(date_key) DO UPDATE SET
                    daily_trimp = excluded.daily_trimp,
                    atl = excluded.atl,
                    ctl = excluded.ctl,
                    tsb = excluded.tsb,
                    recovery_score = excluded.recovery_score,
                    readiness_score = excluded.readiness_score,
                    recovery_drivers_json = excluded.recovery_drivers_json,
                    calc_version = excluded.calc_version;
            """
            for item in items {
                try db.run(sql, bindings: [
                    .text(item.dateKey),
                    .real(item.dailyTrimp),
                    .real(item.atl),
                    .real(item.ctl),
                    .real(item.tsb),
                    .optionalReal(item.recoveryScore),
                    .optionalReal(item.readinessScore),
                    .optionalText(item.recoveryDriversJSON),
                    .text(item.calcVersion)
                ])
            }
        }
    }

    public func fetchDailyPerformance(limitDays: Int = 90) throws -> [DailyPerformance] {
        let rows = try db.query(
            "SELECT * FROM daily_performance ORDER BY date_key DESC LIMIT ?;",
            bindings: [.integer(Int64(limitDays))]
        )
        return rows.compactMap { row in
            guard let dateKey = row.string("date_key") else { return nil }
            return DailyPerformance(
                dateKey: dateKey,
                dailyTrimp: row.double("daily_trimp") ?? 0,
                atl: row.double("atl") ?? 0,
                ctl: row.double("ctl") ?? 0,
                tsb: row.double("tsb") ?? 0,
                recoveryScore: row.double("recovery_score"),
                readinessScore: row.double("readiness_score"),
                recoveryDriversJSON: row.string("recovery_drivers_json"),
                calcVersion: row.string("calc_version") ?? AlgorithmVersion.performance
            )
        }
    }

    // MARK: - Athlete Profile, Device ID & Sync Cursors

    public func saveAthleteProfile(_ profile: AthleteProfile) throws {
        try saveStateValue(profile, forKey: "athlete_profile")
    }

    public func fetchAthleteProfile() throws -> AthleteProfile {
        (try fetchStateValue(AthleteProfile.self, forKey: "athlete_profile")) ?? AthleteProfile()
    }

    public func localDeviceID() throws -> String {
        if let existing = try fetchStateValue(String.self, forKey: "local_device_id") {
            return existing
        }
        let created = UUID().uuidString
        try saveStateValue(created, forKey: "local_device_id")
        return created
    }

    public func lastSyncDate(forPeer peerKey: String) throws -> Date {
        (try fetchStateValue(Date.self, forKey: "sync_cursor_\(peerKey)")) ?? .distantPast
    }

    public func saveLastSyncDate(_ date: Date, forPeer peerKey: String) throws {
        try saveStateValue(date, forKey: "sync_cursor_\(peerKey)")
    }

    public func saveStateValue<T: Encodable>(_ value: T, forKey key: String) throws {
        let json = String(data: try JSONEncoder().encode(value), encoding: .utf8) ?? "{}"
        try db.run(
            """
            INSERT INTO app_state (key, value_json, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at;
            """,
            bindings: [.text(key), .text(json), .date(Date())]
        )
    }

    public func fetchStateValue<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        let rows = try db.query("SELECT value_json FROM app_state WHERE key = ? LIMIT 1;", bindings: [.text(key)])
        guard let json = rows.first?.string("value_json"), let data = json.data(using: .utf8) else {
            return nil
        }
        return try JSONDecoder().decode(type, from: data)
    }

    // MARK: - Independent Delta Sync Export & Transactional Merge

    public func exportDelta(since: Date, deviceName: String) throws -> SyncDeltaPayload {
        // 1. Все тренировки, обновлённые напрямую или через user_updated_at или через обновлённый трек
        let workoutRows = try db.query(
            """
            SELECT DISTINCT w.* FROM workouts w
            LEFT JOIN workout_tracks t ON t.workout_id = w.id
            WHERE w.updated_at > ? OR COALESCE(w.user_updated_at, 0) > ? OR COALESCE(t.updated_at, 0) > ?
            ORDER BY w.updated_at ASC;
            """,
            bindings: [.date(since), .date(since), .date(since)]
        )
        let workouts = workoutRows.compactMap(mapWorkout)

        // 2. Треки с собственным updated_at > since (и треки обновлённых тренировок)
        var tracksByID: [UUID: WorkoutTrack] = [:]
        let changedTrackRows = try db.query(
            "SELECT * FROM workout_tracks WHERE updated_at > ?;",
            bindings: [.date(since)]
        )
        for row in changedTrackRows {
            if let wid = row.uuid("workout_id"), let track = try mapTrack(row, fallbackWorkoutID: wid) {
                tracksByID[wid] = track
            }
        }
        var events: [WorkoutEvent] = []
        var laps: [SwimLap] = []
        for w in workouts {
            if tracksByID[w.id] == nil, let track = try fetchTrack(workoutID: w.id) {
                tracksByID[w.id] = track
            }
            events.append(contentsOf: try fetchWorkoutEvents(workoutID: w.id))
            laps.append(contentsOf: try fetchSwimLaps(workoutID: w.id))
        }

        // 3. Watch-аннотации и погода
        let annRows = try db.query(
            "SELECT * FROM watch_workout_annotations WHERE updated_at > ?;",
            bindings: [.date(since)]
        )
        let annotations = annRows.compactMap(mapWatchAnnotation)

        let weatherRows = try db.query(
            "SELECT weather_json FROM workout_weather WHERE updated_at > ?;",
            bindings: [.date(since)]
        )
        let weatherItems: [WorkoutWeather] = weatherRows.compactMap { row in
            guard let json = row.string("weather_json"), let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(WorkoutWeather.self, from: data)
        }

        // 4. Биометрия
        let bioRows = try db.query(
            "SELECT * FROM daily_biometrics WHERE updated_at > ? ORDER BY date_key ASC;",
            bindings: [.date(since)]
        )
        let biometrics: [DailyBiometrics] = bioRows.compactMap { row in
            guard let key = row.string("date_key") else { return nil }
            return DailyBiometrics(
                dateKey: key,
                restingHeartRateBpm: row.double("rhr_bpm"),
                hrvSDNNMs: row.double("hrv_sdnn_ms"),
                hrvRMSSDMs: row.double("hrv_rmssd_ms"),
                sleepTotalMinutes: row.double("sleep_total_min"),
                sleepDeepMinutes: row.double("sleep_deep_min"),
                sleepREMMinutes: row.double("sleep_rem_min"),
                sleepCoreMinutes: row.double("sleep_core_min"),
                respiratoryRate: row.double("respiratory_rate"),
                vo2Max: row.double("vo2max"),
                wristTempDeltaC: row.double("wrist_temp_delta"),
                updatedAt: row.date("updated_at") ?? Date()
            )
        }

        // 5. Записи ЭКГ (Apple Watch Lead I)
        let ecgRows = try db.query(
            "SELECT * FROM ecg_recordings WHERE updated_at > ? ORDER BY start_date DESC LIMIT 25;",
            bindings: [.date(since)]
        )
        let ecgs = ecgRows.compactMap { mapECG($0, includeVoltage: true) }

        let profile = try fetchAthleteProfile()
        let devID = try localDeviceID()
        return SyncDeltaPayload(
            deviceID: devID,
            deviceName: deviceName,
            workouts: workouts,
            tracks: Array(tracksByID.values),
            events: events,
            watchAnnotations: annotations,
            weather: weatherItems,
            swimLaps: laps,
            dailyBiometrics: biometrics,
            ecgRecordings: ecgs,
            athleteProfile: profile
        )
    }

    /// Транзакционное применение дельты. Возвращает список ID тренировок, требующих пересчёта метрик.
    @discardableResult
    public func mergeDelta(_ payload: SyncDeltaPayload) throws -> Set<UUID> {
        var affectedWorkouts = Set<UUID>()
        try db.transaction {
            for workout in payload.workouts {
                try upsertWorkout(workout)
                affectedWorkouts.insert(workout.id)
            }
            for track in payload.tracks {
                // Сохраняем трек только если тренировка уже есть в таблице workouts
                if try fetchWorkout(id: track.workoutID) != nil {
                    try saveTrack(track)
                    affectedWorkouts.insert(track.workoutID)
                }
            }
            let eventsByWorkout = Dictionary(grouping: payload.events, by: \.workoutID)
            for (workoutID, evs) in eventsByWorkout {
                if try fetchWorkout(id: workoutID) != nil {
                    try replaceWorkoutEvents(workoutID: workoutID, events: evs)
                    affectedWorkouts.insert(workoutID)
                }
            }
            for ann in payload.watchAnnotations {
                try upsertWatchAnnotation(ann)
                if try fetchWorkout(id: ann.workoutID) != nil {
                    affectedWorkouts.insert(ann.workoutID)
                }
            }
            for wItem in payload.weather {
                if try fetchWorkout(id: wItem.workoutID) != nil {
                    try saveWorkoutWeather(wItem)
                }
            }
            let lapsByWorkout = Dictionary(grouping: payload.swimLaps, by: \.workoutID)
            for (workoutID, laps) in lapsByWorkout {
                if try fetchWorkout(id: workoutID) != nil {
                    try replaceSwimLaps(workoutID: workoutID, laps: laps)
                    affectedWorkouts.insert(workoutID)
                }
            }
            for bio in payload.dailyBiometrics {
                try upsertDailyBiometrics(bio)
            }
            for ecg in payload.ecgRecordings {
                try upsertECGRecording(ecg)
            }
            if let incomingProfile = payload.athleteProfile {
                let current = try fetchAthleteProfile()
                if incomingProfile.updatedAt >= current.updatedAt {
                    try saveAthleteProfile(incomingProfile)
                }
            }
        }
        return affectedWorkouts
    }

    // MARK: - Private Mapping

    private func mapWorkout(_ row: SQLiteRow) -> Workout? {
        guard
            let id = row.uuid("id"),
            let sportRaw = row.string("sport_type"),
            let sport = SportType(rawValue: sportRaw),
            let start = row.date("start_date"),
            let end = row.date("end_date")
        else { return nil }

        return Workout(
            id: id,
            sportType: sport,
            startDate: start,
            endDate: end,
            durationSec: row.double("duration_sec") ?? 0,
            movingDurationSec: row.double("moving_duration_sec"),
            distanceMeters: row.double("distance_m"),
            elevationGainMeters: row.double("elevation_gain_m"),
            elevationLossMeters: row.double("elevation_loss_m"),
            avgHeartRate: row.double("avg_hr"),
            maxHeartRate: row.double("max_hr"),
            activeEnergyKcal: row.double("active_energy_kcal"),
            trimp: row.double("trimp"),
            includeInTrainingLoad: row.int("include_in_load").map { $0 != 0 },
            rpe: row.int("rpe"),
            rpeIsEstimated: row.int("rpe_is_estimated").map { $0 != 0 },
            heartRateRecovery1Min: row.double("hrr_1min"),
            avgRunningPowerWatts: row.double("run_power_w"),
            avgGroundContactTimeMs: row.double("run_gct_ms"),
            avgVerticalOscillationCm: row.double("run_vert_osc_cm"),
            avgStrideLengthM: row.double("run_stride_m"),
            snowCondition: row.string("snow_condition").flatMap(SnowCondition.init(rawValue:)),
            temperatureCelsius: row.double("temperature_c"),
            poolLengthMeters: row.double("pool_length_m"),
            notes: row.string("notes"),
            sourceApp: row.string("source_app") ?? "Apple Workout",
            calcVersion: row.string("calc_version"),
            updatedAt: row.date("updated_at") ?? start,
            userUpdatedAt: row.date("user_updated_at"),
            isDeleted: row.bool("is_deleted")
        )
    }

    private func mapTrack(_ row: SQLiteRow, fallbackWorkoutID: UUID) throws -> WorkoutTrack? {
        let gps: [GPSPoint] = try row.data("gps_points_lzfse").map {
            try TrackCompression.decompress([GPSPoint].self, from: $0)
        } ?? []
        let hr: [HRPoint] = try row.data("hr_points_lzfse").map {
            try TrackCompression.decompress([HRPoint].self, from: $0)
        } ?? []
        return WorkoutTrack(
            workoutID: row.uuid("workout_id") ?? fallbackWorkoutID,
            gpsPoints: gps,
            hrPoints: hr,
            motionSummaryJSON: row.string("motion_summary_json"),
            updatedAt: row.date("updated_at") ?? Date()
        )
    }

    private func mapWatchAnnotation(_ row: SQLiteRow) -> WatchWorkoutAnnotation? {
        guard let wid = row.uuid("workout_id") else { return nil }
        return WatchWorkoutAnnotation(
            workoutID: wid,
            sportType: row.string("sport_type").flatMap(SportType.init(rawValue:)),
            snowCondition: row.string("snow_condition").flatMap(SnowCondition.init(rawValue:)),
            motionSummaryJSON: row.string("motion_summary_json"),
            updatedAt: row.date("updated_at") ?? Date()
        )
    }
}
