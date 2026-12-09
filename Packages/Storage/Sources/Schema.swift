import GRDB

/// Database schema, one registered migration per released change.
///
/// Conventions: instants are `REAL` seconds since 1970 (UTC); calendar days are `TEXT`
/// `YYYY-MM-DD`; identifiers are `TEXT` UUID strings; enums are stored by raw value. Units are SI.
/// Never edit a migration that has shipped: add a new one.
enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: v1)
        }
        migrator.registerMigration("v2-imported-scores") { db in
            // Scores computed by another product (the member's own WHOOP export). Kept apart from
            // daily_metrics: they are only ever plotted next to our scores, labelled as imported.
            try db.execute(sql: """
            CREATE TABLE imported_score (
                day TEXT NOT NULL, source TEXT NOT NULL,
                recovery REAL, day_strain REAL, sleep_performance REAL,
                PRIMARY KEY (day, source)
            ) WITHOUT ROWID;
            """)
        }
        return migrator
    }

    // High-volume sample tables are WITHOUT ROWID with (time, source) as the key: re-importing the
    // same sample from the same source is a no-op, and range scans by time use the primary key.
    private static let v1 = """
    CREATE TABLE source (
        id TEXT PRIMARY KEY NOT NULL,
        origin_key TEXT NOT NULL UNIQUE,
        kind TEXT NOT NULL,
        source_name TEXT, bundle_id TEXT, product_type TEXT,
        device_name TEXT, device_manufacturer TEXT, device_model TEXT,
        profile_id TEXT,
        priority INTEGER NOT NULL,
        connected_at REAL NOT NULL
    );

    CREATE TABLE hr_sample (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        bpm REAL NOT NULL, context TEXT NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE hrv_sample (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        metric TEXT NOT NULL, value_ms REAL NOT NULL, context TEXT NOT NULL,
        PRIMARY KEY (ts, source_id, metric)
    ) WITHOUT ROWID;
    CREATE TABLE rr_interval (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        ms REAL NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE resting_hr (
        day TEXT NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        method TEXT NOT NULL, ts REAL NOT NULL, bpm REAL NOT NULL,
        PRIMARY KEY (day, source_id, method)
    ) WITHOUT ROWID;
    CREATE INDEX resting_hr_ts ON resting_hr(ts);
    CREATE TABLE resp_rate (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        brpm REAL NOT NULL, context TEXT NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE spo2 (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        pct REAL NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE wrist_temp (
        day TEXT NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        ts REAL NOT NULL, celsius REAL NOT NULL, kind TEXT NOT NULL,
        PRIMARY KEY (day, source_id)
    ) WITHOUT ROWID;
    CREATE INDEX wrist_temp_ts ON wrist_temp(ts);
    CREATE TABLE vo2max (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        value REAL NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE steps (
        ts_start REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        ts_end REAL NOT NULL, count REAL NOT NULL,
        PRIMARY KEY (ts_start, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE active_energy (
        ts_start REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        ts_end REAL NOT NULL, kcal REAL NOT NULL,
        PRIMARY KEY (ts_start, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE body_mass (
        ts REAL NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        kg REAL NOT NULL,
        PRIMARY KEY (ts, source_id)
    ) WITHOUT ROWID;
    CREATE TABLE menstrual_flow (
        day TEXT NOT NULL, source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        level TEXT NOT NULL,
        PRIMARY KEY (day, source_id)
    ) WITHOUT ROWID;

    CREATE TABLE sleep_session (
        id TEXT PRIMARY KEY NOT NULL,
        source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        start REAL NOT NULL, "end" REAL NOT NULL, tz TEXT NOT NULL, is_nap INTEGER NOT NULL,
        in_bed_s REAL NOT NULL, asleep_s REAL NOT NULL, awake_s REAL NOT NULL,
        light_s REAL NOT NULL, deep_s REAL NOT NULL, rem_s REAL NOT NULL,
        latency_s REAL, efficiency REAL
    );
    CREATE INDEX sleep_session_end ON sleep_session("end");
    CREATE TABLE sleep_stage (
        session_id TEXT NOT NULL REFERENCES sleep_session(id) ON DELETE CASCADE,
        start REAL NOT NULL, "end" REAL NOT NULL, stage TEXT NOT NULL
    );
    CREATE INDEX sleep_stage_session ON sleep_stage(session_id, start);

    CREATE TABLE cycle (
        id TEXT PRIMARY KEY NOT NULL,
        wake_day TEXT NOT NULL UNIQUE,
        start REAL NOT NULL, "end" REAL, tz TEXT NOT NULL
    );
    CREATE TABLE daily_metrics (
        cycle_id TEXT PRIMARY KEY NOT NULL REFERENCES cycle(id) ON DELETE CASCADE,
        hrv_ms REAL, hrv_metric TEXT, rhr REAL, resp_rate REAL, spo2 REAL, temp_delta REAL,
        sleep_need_s REAL, sleep_actual_s REAL, sleep_performance REAL, sleep_consistency REAL,
        sleep_debt_s REAL, recovery INTEGER, recovery_mode TEXT, day_strain REAL, cardio_load REAL,
        muscular_load REAL, stress_avg REAL, calories REAL, steps REAL, source_profile_id TEXT,
        computed_at REAL NOT NULL, algo_version TEXT NOT NULL
    );
    CREATE TABLE baseline (
        metric TEXT NOT NULL, source_id TEXT NOT NULL DEFAULT '', hrv_metric TEXT NOT NULL DEFAULT '',
        as_of TEXT NOT NULL, window_days INTEGER NOT NULL, mean REAL NOT NULL, sd REAL NOT NULL,
        n INTEGER NOT NULL,
        PRIMARY KEY (metric, source_id, hrv_metric, as_of)
    ) WITHOUT ROWID;

    CREATE TABLE workout (
        id TEXT PRIMARY KEY NOT NULL,
        source_id TEXT NOT NULL REFERENCES source(id) ON DELETE CASCADE,
        external_id TEXT,
        start REAL NOT NULL, "end" REAL NOT NULL, tz TEXT NOT NULL, type TEXT NOT NULL,
        avg_hr REAL, max_hr REAL, kcal REAL, distance_m REAL, notes TEXT, routine_id TEXT,
        strain REAL, trimp REAL, muscular_load REAL
    );
    CREATE INDEX workout_start ON workout(start);
    CREATE UNIQUE INDEX workout_external ON workout(source_id, external_id) WHERE external_id IS NOT NULL;
    CREATE TABLE workout_set (
        id TEXT PRIMARY KEY NOT NULL,
        workout_id TEXT NOT NULL REFERENCES workout(id) ON DELETE CASCADE,
        exercise_id TEXT NOT NULL, position INTEGER NOT NULL, superset_group INTEGER,
        set_type TEXT NOT NULL, reps INTEGER, weight_kg REAL, duration_s REAL, distance_m REAL,
        rpe REAL, rir INTEGER, rest_s REAL, completed_at REAL
    );
    CREATE INDEX workout_set_workout ON workout_set(workout_id, position);
    CREATE INDEX workout_set_exercise ON workout_set(exercise_id, completed_at);
    CREATE TABLE routine (
        id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, notes TEXT
    );
    CREATE TABLE routine_item (
        routine_id TEXT NOT NULL REFERENCES routine(id) ON DELETE CASCADE,
        position INTEGER NOT NULL, exercise_id TEXT NOT NULL, superset_group INTEGER,
        target_sets INTEGER NOT NULL, target_reps_min INTEGER, target_reps_max INTEGER,
        target_rpe REAL, rest_s REAL,
        PRIMARY KEY (routine_id, position)
    ) WITHOUT ROWID;
    CREATE TABLE personal_record (
        exercise_id TEXT NOT NULL, kind TEXT NOT NULL, value REAL NOT NULL, at_weight_kg REAL,
        workout_set_id TEXT REFERENCES workout_set(id) ON DELETE SET NULL,
        achieved_at REAL NOT NULL
    );
    CREATE INDEX personal_record_exercise ON personal_record(exercise_id, kind, achieved_at);
    CREATE TABLE muscle_stimulus (
        workout_id TEXT NOT NULL REFERENCES workout(id) ON DELETE CASCADE,
        muscle TEXT NOT NULL, stimulus REAL NOT NULL,
        PRIMARY KEY (workout_id, muscle)
    ) WITHOUT ROWID;
    CREATE TABLE muscle_fatigue (
        day TEXT NOT NULL, muscle TEXT NOT NULL, fatigue REAL NOT NULL,
        PRIMARY KEY (day, muscle)
    ) WITHOUT ROWID;

    CREATE TABLE journal_question (
        id TEXT PRIMARY KEY NOT NULL, text TEXT NOT NULL, kind TEXT NOT NULL
    );
    CREATE TABLE journal_entry (
        cycle_id TEXT NOT NULL REFERENCES cycle(id) ON DELETE CASCADE,
        question_id TEXT NOT NULL REFERENCES journal_question(id) ON DELETE CASCADE,
        value REAL NOT NULL,
        PRIMARY KEY (cycle_id, question_id)
    ) WITHOUT ROWID;

    CREATE TABLE user_profile (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        sex_for_formulas TEXT NOT NULL, birth_year INTEGER, height_cm REAL, weight_kg REAL,
        hr_max_override REAL, hr_rest_override REAL, sleep_baseline_override_s REAL, units TEXT NOT NULL
    );
    CREATE TABLE settings (
        key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL
    ) WITHOUT ROWID;
    CREATE TABLE sync_cursor (
        adapter TEXT NOT NULL, data_type TEXT NOT NULL, anchor BLOB NOT NULL,
        PRIMARY KEY (adapter, data_type)
    ) WITHOUT ROWID;
    """
}
