import CoreModels
import Foundation
import GRDB

/// Workouts, logged sets, routines, personal records and the cached muscle stimulus and fatigue.
public struct WorkoutRepository: Sendable {
    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    // MARK: Workouts

    /// Adds or updates a workout. A workout with the same `externalID` from the same source
    /// updates the stored row and keeps its id, so logged sets stay attached. Returns the stored id.
    @discardableResult
    public func save(_ workout: Workout, sourceID: UUID, externalID: String? = nil) async throws -> UUID {
        try await database.writer.write { db in
            var id = workout.id
            if let externalID,
               let existing = try String.fetchOne(
                   db,
                   sql: "SELECT id FROM workout WHERE source_id = ? AND external_id = ?",
                   arguments: [sourceID.uuidString, externalID]
               ),
               let existingID = UUID(uuidString: existing) {
                id = existingID
            }
            try db.execute(
                sql: """
                INSERT INTO workout (id, source_id, external_id, start, "end", tz, type, avg_hr, max_hr, kcal,
                    distance_m, notes, routine_id, strain, trimp, muscular_load)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    source_id = excluded.source_id, external_id = excluded.external_id, start = excluded.start,
                    "end" = excluded."end", tz = excluded.tz, type = excluded.type, avg_hr = excluded.avg_hr,
                    max_hr = excluded.max_hr, kcal = excluded.kcal, distance_m = excluded.distance_m,
                    notes = excluded.notes, routine_id = excluded.routine_id, strain = excluded.strain,
                    trimp = excluded.trimp, muscular_load = excluded.muscular_load
                """,
                arguments: [
                    id.uuidString, sourceID.uuidString, externalID, workout.start.unix, workout.end.unix,
                    workout.timeZoneID, workout.type.rawValue, workout.averageHeartRate, workout.maxHeartRate,
                    workout.kilocalories, workout.distanceMeters, workout.notes, workout.routineID?.uuidString,
                    workout.strain, workout.trimp, workout.muscularLoad
                ]
            )
            return id
        }
    }

    /// Workouts with `from <= start < to`, oldest first.
    public func workouts(startingFrom from: Date, to: Date) async throws -> [Sourced<Workout>] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM workout WHERE start >= ? AND start < ? ORDER BY start",
                arguments: [from.unix, to.unix]
            ).map(Self.workout)
        }
    }

    public func workout(id: UUID) async throws -> Sourced<Workout>? {
        try await database.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM workout WHERE id = ?", arguments: [id.uuidString]).map(Self.workout)
        }
    }

    /// Sets the cardio load and strain of workouts without touching anything else about them.
    public func updateScores(_ scores: [(id: UUID, trimp: Double, strain: Double)]) async throws {
        guard !scores.isEmpty else { return }
        let rows = scores.map { (id: $0.id.uuidString, trimp: $0.trimp, strain: $0.strain) }
        try await database.writer.write { db in
            let statement = try db.cachedStatement(sql: "UPDATE workout SET trimp = ?, strain = ? WHERE id = ?")
            for row in rows {
                try statement.execute(arguments: [row.trimp, row.strain, row.id])
            }
        }
    }

    /// Deletes a workout with its sets and cached stimulus.
    public func deleteWorkout(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM workout WHERE id = ?", arguments: [id.uuidString])
        }
    }

    /// Deletes workouts a source reports as removed. Returns how many rows went.
    @discardableResult
    public func deleteWorkouts(externalIDs: [String], sourceID: UUID) async throws -> Int {
        guard !externalIDs.isEmpty else { return 0 }
        return try await database.writer.write { db in
            var deleted = 0
            for externalID in externalIDs {
                try db.execute(
                    sql: "DELETE FROM workout WHERE source_id = ? AND external_id = ?",
                    arguments: [sourceID.uuidString, externalID]
                )
                deleted += db.changesCount
            }
            return deleted
        }
    }

    // MARK: Sets

    /// Adds or updates sets by id.
    public func save(_ sets: [WorkoutSet]) async throws {
        guard !sets.isEmpty else { return }
        try await database.writer.write { db in
            let statement = try db.cachedStatement(sql: """
                INSERT OR REPLACE INTO workout_set (id, workout_id, exercise_id, position, superset_group, set_type,
                    reps, weight_kg, duration_s, distance_m, rpe, rir, rest_s, completed_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            for set in sets {
                try statement.execute(arguments: [
                    set.id.uuidString, set.workoutID.uuidString, set.exerciseID, set.order, set.supersetGroup,
                    set.setType.rawValue, set.reps, set.weightKg, set.durationSeconds, set.distanceMeters,
                    set.rpe, set.rir, set.restSeconds, set.completedAt?.unix
                ])
            }
        }
    }

    /// Sets of one workout in logged order.
    public func sets(workoutID: UUID) async throws -> [WorkoutSet] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM workout_set WHERE workout_id = ? ORDER BY position, completed_at",
                arguments: [workoutID.uuidString]
            ).map(Self.set)
        }
    }

    /// Completed sets of one exercise before an instant, newest first. Feeds "previous session"
    /// values, PR detection and progression.
    public func completedSets(exerciseID: String, before: Date, limit: Int) async throws -> [WorkoutSet] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT * FROM workout_set WHERE exercise_id = ? AND completed_at IS NOT NULL AND completed_at < ?
                ORDER BY completed_at DESC, position DESC LIMIT ?
                """,
                arguments: [exerciseID, before.unix, limit]
            ).map(Self.set)
        }
    }

    public func deleteSet(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM workout_set WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: Routines

    /// Adds or updates a routine and replaces its items.
    public func save(_ routine: Routine) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO routine (id, name, notes) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, notes = excluded.notes
                """,
                arguments: [routine.id.uuidString, routine.name, routine.notes]
            )
            try db.execute(sql: "DELETE FROM routine_item WHERE routine_id = ?", arguments: [routine.id.uuidString])
            for item in routine.items {
                try db.execute(
                    sql: """
                    INSERT INTO routine_item (routine_id, position, exercise_id, superset_group, target_sets,
                        target_reps_min, target_reps_max, target_rpe, rest_s)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        routine.id.uuidString, item.order, item.exerciseID, item.supersetGroup, item.targetSets,
                        item.targetRepsMin, item.targetRepsMax, item.targetRPE, item.restSeconds
                    ]
                )
            }
        }
    }

    /// All routines by name, with their items in order.
    public func routines() async throws -> [Routine] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM routine ORDER BY name COLLATE NOCASE").map { row in
                let id = try row.uuid("id", table: "routine")
                let items = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM routine_item WHERE routine_id = ? ORDER BY position",
                    arguments: [id.uuidString]
                ).map { item in
                    RoutineItem(
                        order: item["position"],
                        exerciseID: item["exercise_id"],
                        supersetGroup: item["superset_group"],
                        targetSets: item["target_sets"],
                        targetRepsMin: item["target_reps_min"],
                        targetRepsMax: item["target_reps_max"],
                        targetRPE: item["target_rpe"],
                        restSeconds: item["rest_s"]
                    )
                }
                return Routine(id: id, name: row["name"], notes: row["notes"], items: items)
            }
        }
    }

    public func deleteRoutine(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM routine WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: Personal records

    public func add(_ records: [PersonalRecord]) async throws {
        guard !records.isEmpty else { return }
        try await database.writer.write { db in
            for record in records {
                try db.execute(
                    sql: """
                    INSERT INTO personal_record (exercise_id, kind, value, at_weight_kg, workout_set_id, achieved_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        record.exerciseID, record.kind.rawValue, record.value, record.atWeightKg,
                        record.workoutSetID?.uuidString, record.achievedAt.unix
                    ]
                )
            }
        }
    }

    /// Records of one exercise, newest first.
    public func personalRecords(exerciseID: String) async throws -> [PersonalRecord] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM personal_record WHERE exercise_id = ? ORDER BY achieved_at DESC",
                arguments: [exerciseID]
            ).map(Self.record)
        }
    }

    /// The newest records across all exercises (the PR feed).
    public func recentPersonalRecords(limit: Int) async throws -> [PersonalRecord] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM personal_record ORDER BY achieved_at DESC LIMIT ?", arguments: [limit])
                .map(Self.record)
        }
    }

    // MARK: Muscle stimulus and fatigue

    /// Replaces the cached stimulus of one workout.
    public func replaceStimulus(workoutID: UUID, with stimulus: [MuscleStimulus]) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM muscle_stimulus WHERE workout_id = ?", arguments: [workoutID.uuidString])
            for item in stimulus {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO muscle_stimulus (workout_id, muscle, stimulus) VALUES (?, ?, ?)",
                    arguments: [workoutID.uuidString, item.muscle.rawValue, item.stimulus]
                )
            }
        }
    }

    /// Cached stimulus of every workout with `from <= start < to`.
    public func stimulus(forWorkoutsStartingFrom from: Date, to: Date) async throws -> [MuscleStimulus] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT s.* FROM muscle_stimulus s JOIN workout w ON w.id = s.workout_id
                WHERE w.start >= ? AND w.start < ? ORDER BY w.start, s.muscle
                """,
                arguments: [from.unix, to.unix]
            ).map { row in
                MuscleStimulus(
                    workoutID: try row.uuid("workout_id", table: "muscle_stimulus"),
                    muscle: try row.raw("muscle", table: "muscle_stimulus"),
                    stimulus: row["stimulus"]
                )
            }
        }
    }

    /// Replaces the fatigue estimates of one day.
    public func replaceFatigue(day: LocalDay, with fatigue: [MuscleFatigue]) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM muscle_fatigue WHERE day = ?", arguments: [day.description])
            for item in fatigue {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO muscle_fatigue (day, muscle, fatigue) VALUES (?, ?, ?)",
                    arguments: [day.description, item.muscle.rawValue, item.fatigue]
                )
            }
        }
    }

    public func fatigue(day: LocalDay) async throws -> [MuscleFatigue] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM muscle_fatigue WHERE day = ? ORDER BY muscle", arguments: [day.description])
                .map { row in
                    MuscleFatigue(
                        day: try row.day("day", table: "muscle_fatigue"),
                        muscle: try row.raw("muscle", table: "muscle_fatigue"),
                        fatigue: row["fatigue"]
                    )
                }
        }
    }

    // MARK: Row mapping

    private static func workout(_ row: Row) throws -> Sourced<Workout> {
        let workout = Workout(
            id: try row.uuid("id", table: "workout"),
            start: row.date("start"),
            end: row.date("end"),
            timeZoneID: row["tz"],
            type: try row.raw("type", table: "workout"),
            averageHeartRate: row["avg_hr"],
            maxHeartRate: row["max_hr"],
            kilocalories: row["kcal"],
            distanceMeters: row["distance_m"],
            notes: row["notes"],
            routineID: row.optionalUUID("routine_id"),
            strain: row["strain"],
            trimp: row["trimp"],
            muscularLoad: row["muscular_load"]
        )
        return Sourced(sourceID: try row.uuid("source_id", table: "workout"), value: workout)
    }

    private static func set(_ row: Row) throws -> WorkoutSet {
        WorkoutSet(
            id: try row.uuid("id", table: "workout_set"),
            workoutID: try row.uuid("workout_id", table: "workout_set"),
            exerciseID: row["exercise_id"],
            order: row["position"],
            supersetGroup: row["superset_group"],
            setType: try row.raw("set_type", table: "workout_set"),
            reps: row["reps"],
            weightKg: row["weight_kg"],
            durationSeconds: row["duration_s"],
            distanceMeters: row["distance_m"],
            rpe: row["rpe"],
            rir: row["rir"],
            restSeconds: row["rest_s"],
            completedAt: row.optionalDate("completed_at")
        )
    }

    private static func record(_ row: Row) throws -> PersonalRecord {
        PersonalRecord(
            exerciseID: row["exercise_id"],
            kind: try row.raw("kind", table: "personal_record"),
            value: row["value"],
            atWeightKg: row["at_weight_kg"],
            workoutSetID: row.optionalUUID("workout_set_id"),
            achievedAt: row.date("achieved_at")
        )
    }
}
