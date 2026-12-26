import Foundation

public enum DatabaseMigrations {
    public static let currentVersion = 5

    public static func migrate(_ db: SQLiteDatabase) throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                applied_at REAL NOT NULL
            );
        """)

        let rows = try db.query("SELECT COALESCE(MAX(version), 0) AS v FROM schema_migrations;")
        var existingVersion = rows.first?.int("v") ?? 0

        if existingVersion < 1 {
            try db.transaction {
                try applyV1(db)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                    bindings: [.integer(1), .date(Date())]
                )
            }
            existingVersion = 1
        }

        if existingVersion < 2 {
            try db.transaction {
                try applyV2(db)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                    bindings: [.integer(2), .date(Date())]
                )
            }
            existingVersion = 2
        }

        if existingVersion < 3 {
            try db.transaction {
                try applyV3(db)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                    bindings: [.integer(3), .date(Date())]
                )
            }
            existingVersion = 3
        }

        if existingVersion < 4 {
            try db.transaction {
                try applyV4(db)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                    bindings: [.integer(4), .date(Date())]
                )
            }
            existingVersion = 4
        }

        if existingVersion < 5 {
            try db.transaction {
                try applyV5(db)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                    bindings: [.integer(5), .date(Date())]
                )
            }
        }
    }

    private static func applyV5(_ db: SQLiteDatabase) throws {
        try db.execute("""
            ALTER TABLE workouts ADD COLUMN rpe_is_estimated INTEGER;
            ALTER TABLE workouts ADD COLUMN hrr_1min REAL;
            ALTER TABLE workouts ADD COLUMN run_power_w REAL;
            ALTER TABLE workouts ADD COLUMN run_gct_ms REAL;
            ALTER TABLE workouts ADD COLUMN run_vert_osc_cm REAL;
            ALTER TABLE workouts ADD COLUMN run_stride_m REAL;
            ALTER TABLE daily_biometrics ADD COLUMN hrv_rmssd_ms REAL;

            CREATE TABLE IF NOT EXISTS ecg_recordings (
                id TEXT PRIMARY KEY,
                start_date REAL NOT NULL,
                duration_sec REAL NOT NULL,
                classification TEXT NOT NULL,
                avg_hr REAL,
                sampling_hz REAL NOT NULL,
                symptoms_json TEXT,
                voltage_lzfse BLOB,
                rr_summary_json TEXT,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_ecg_start_date ON ecg_recordings(start_date DESC);
            CREATE INDEX IF NOT EXISTS idx_ecg_updated_at ON ecg_recordings(updated_at);
        """)
    }

    private static func applyV4(_ db: SQLiteDatabase) throws {
        try db.execute("ALTER TABLE workouts ADD COLUMN include_in_load INTEGER;")
    }

    private static func applyV3(_ db: SQLiteDatabase) throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS workout_weather (
                workout_id TEXT PRIMARY KEY REFERENCES workouts(id) ON DELETE CASCADE,
                weather_json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_workout_weather_updated ON workout_weather(updated_at);
        """)
    }

    private static func applyV2(_ db: SQLiteDatabase) throws {
        try db.execute("""
            ALTER TABLE workouts ADD COLUMN user_updated_at REAL;

            CREATE TABLE IF NOT EXISTS workout_events (
                id TEXT PRIMARY KEY,
                workout_id TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
                event_type TEXT NOT NULL,
                start_offset_sec REAL NOT NULL,
                end_offset_sec REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_workout_events_workout ON workout_events(workout_id, start_offset_sec);

            CREATE TABLE IF NOT EXISTS watch_workout_annotations (
                workout_id TEXT PRIMARY KEY,
                sport_type TEXT,
                snow_condition TEXT,
                motion_summary_json TEXT,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_watch_annotations_updated ON watch_workout_annotations(updated_at);
            CREATE INDEX IF NOT EXISTS idx_tracks_updated ON workout_tracks(updated_at);
        """)
    }

    private static func applyV1(_ db: SQLiteDatabase) throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS workouts (
                id TEXT PRIMARY KEY,
                sport_type TEXT NOT NULL,
                start_date REAL NOT NULL,
                end_date REAL NOT NULL,
                duration_sec REAL NOT NULL,
                moving_duration_sec REAL,
                distance_m REAL,
                elevation_gain_m REAL,
                elevation_loss_m REAL,
                avg_hr REAL,
                max_hr REAL,
                active_energy_kcal REAL,
                trimp REAL,
                rpe INTEGER,
                snow_condition TEXT,
                temperature_c REAL,
                pool_length_m REAL,
                notes TEXT,
                source_app TEXT NOT NULL,
                calc_version TEXT,
                updated_at REAL NOT NULL,
                is_deleted INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_workouts_start_date ON workouts(start_date DESC);
            CREATE INDEX IF NOT EXISTS idx_workouts_sport_date ON workouts(sport_type, start_date DESC);
            CREATE INDEX IF NOT EXISTS idx_workouts_updated_at ON workouts(updated_at);

            CREATE TABLE IF NOT EXISTS workout_tracks (
                workout_id TEXT PRIMARY KEY REFERENCES workouts(id) ON DELETE CASCADE,
                gps_points_lzfse BLOB,
                hr_points_lzfse BLOB,
                motion_summary_json TEXT,
                updated_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS workout_segments (
                id TEXT PRIMARY KEY,
                workout_id TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
                seq_index INTEGER NOT NULL,
                terrain_type TEXT NOT NULL,
                start_offset_sec REAL NOT NULL,
                end_offset_sec REAL NOT NULL,
                distance_m REAL NOT NULL,
                duration_sec REAL NOT NULL,
                elevation_gain_m REAL NOT NULL,
                elevation_loss_m REAL NOT NULL,
                avg_grade_pct REAL NOT NULL,
                avg_speed_mps REAL NOT NULL,
                avg_hr REAL,
                sei REAL
            );
            CREATE INDEX IF NOT EXISTS idx_segments_workout ON workout_segments(workout_id, seq_index);

            CREATE TABLE IF NOT EXISTS ski_metrics (
                workout_id TEXT PRIMARY KEY REFERENCES workouts(id) ON DELETE CASCADE,
                metrics_json TEXT NOT NULL,
                calc_version TEXT NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS swim_laps (
                id TEXT PRIMARY KEY,
                workout_id TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
                lap_index INTEGER NOT NULL,
                start_offset_sec REAL NOT NULL,
                distance_m REAL NOT NULL,
                duration_sec REAL NOT NULL,
                rest_after_sec REAL NOT NULL DEFAULT 0,
                stroke_count INTEGER,
                stroke_style TEXT NOT NULL,
                swolf REAL,
                avg_hr REAL
            );
            CREATE INDEX IF NOT EXISTS idx_swim_laps_workout ON swim_laps(workout_id, lap_index);

            CREATE TABLE IF NOT EXISTS swim_metrics (
                workout_id TEXT PRIMARY KEY REFERENCES workouts(id) ON DELETE CASCADE,
                metrics_json TEXT NOT NULL,
                calc_version TEXT NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS daily_biometrics (
                date_key TEXT PRIMARY KEY,
                rhr_bpm REAL,
                hrv_sdnn_ms REAL,
                sleep_total_min REAL,
                sleep_deep_min REAL,
                sleep_rem_min REAL,
                sleep_core_min REAL,
                respiratory_rate REAL,
                vo2max REAL,
                wrist_temp_delta REAL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_biometrics_updated ON daily_biometrics(updated_at);

            CREATE TABLE IF NOT EXISTS daily_performance (
                date_key TEXT PRIMARY KEY,
                daily_trimp REAL NOT NULL,
                atl REAL NOT NULL,
                ctl REAL NOT NULL,
                tsb REAL NOT NULL,
                recovery_score REAL,
                readiness_score REAL,
                recovery_drivers_json TEXT,
                calc_version TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS app_state (
                key TEXT PRIMARY KEY,
                value_json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
        """)
    }
}
