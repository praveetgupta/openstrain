import CoreModels
import ExerciseLibrary
import Foundation
import Scoring
import Storage

/// Gives the sample strength workouts logged sets, so demo mode and screenshots show a muscle
/// heatmap, records and muscular load. Sample data has workouts but no sets, because exercises
/// belong to the Train tab.
///
/// Only workouts of the sample source are touched. The sets are generated without randomness
/// (two alternating sessions with slowly rising weights), so every run gives the same result,
/// and running it again adds nothing.
enum TrainSampleSets {
    private struct Lift {
        var exerciseID: String
        var sets: Int
        var baseKg: Double
        var stepKg: Double
    }

    private static let sessions: [[Lift]] = [
        [
            Lift(exerciseID: "Barbell_Bench_Press_-_Medium_Grip", sets: 3, baseKg: 60, stepKg: 2.5),
            Lift(exerciseID: "Standing_Military_Press", sets: 3, baseKg: 37.5, stepKg: 2.5),
            Lift(exerciseID: "Triceps_Pushdown", sets: 3, baseKg: 25, stepKg: 2.5),
            Lift(exerciseID: "Side_Lateral_Raise", sets: 2, baseKg: 8, stepKg: 1)
        ],
        [
            Lift(exerciseID: "Barbell_Squat", sets: 3, baseKg: 80, stepKg: 2.5),
            Lift(exerciseID: "Romanian_Deadlift", sets: 3, baseKg: 70, stepKg: 2.5),
            Lift(exerciseID: "Wide-Grip_Lat_Pulldown", sets: 3, baseKg: 50, stepKg: 2.5),
            Lift(exerciseID: "Barbell_Curl", sets: 2, baseKg: 25, stepKg: 2.5)
        ]
    ]
    /// Weight rises by this fraction of the base each time a session comes round.
    private static let progressPerSession = 0.006

    /// Returns how many workouts were given sets.
    @discardableResult
    static func seed(database: AppDatabase) async throws -> Int {
        try await seed(database: database, library: try ExerciseLibrary.bundled(), config: try ScoringConfig.bundled().strength)
    }

    @discardableResult
    static func seed(database: AppDatabase, library: ExerciseLibrary, config: StrengthConfig) async throws -> Int {
        let repository = WorkoutRepository(database)
        let sampleSources = Set(try await SourceRepository(database).all().filter { $0.origin.kind == .sample }.map(\.id))
        let workouts = try await repository.workouts(startingFrom: .distantPast, to: .distantFuture)
            .filter { sampleSources.contains($0.sourceID) && $0.value.type.isStrength }
            .sorted { $0.value.start < $1.value.start }
        guard !workouts.isEmpty else { return 0 }
        let bodyweight = try await ProfileRepository(database).profile()?.weightKg
        let window = Double(config.muscularLoad.medianWindowDays) * 86_400

        var earlier: [(end: Date, load: Double)] = []
        var records: [String: [PersonalRecord]] = [:]
        var seeded = 0
        for (index, stored) in workouts.enumerated() {
            let workout = stored.value
            let recent = earlier.filter { $0.end >= workout.end.addingTimeInterval(-window) }.map(\.load)
            let existing = try await repository.sets(workoutID: workout.id)
            var scored = workout
            var sets = existing
            if existing.isEmpty {
                let entries = entries(forSession: index, workout: workout, library: library)
                for exerciseID in entries.map(\.exerciseID) where records[exerciseID] == nil {
                    records[exerciseID] = try await repository.personalRecords(exerciseID: exerciseID)
                }
                let history = WorkoutScorer.History(
                    earlierSessionLoads: recent, records: entries.flatMap { records[$0.exerciseID] ?? [] },
                    bodyweightKg: bodyweight
                )
                let finished = WorkoutScorer.score(workout: workout, entries: entries, history: history, config: config).finished
                try await repository.save(finished.sets)
                try await repository.replaceStimulus(workoutID: workout.id, with: finished.stimulus)
                try await repository.add(finished.newRecords)
                for record in finished.newRecords { records[record.exerciseID, default: []].append(record) }
                scored = finished.workout
                sets = finished.sets
                seeded += 1
            }
            let load = MuscularLoad.session(
                sets: sets, exercises: exercises(for: sets, library: library), bodyweightKg: bodyweight, config: config
            ).total
            if existing.isEmpty || workout.muscularLoad == nil {
                scored.muscularLoad = MuscularLoad.normalised(sessionLoad: load, earlierSessionLoads: recent, config: config)
                // Sample workouts are stored with their own id as external id; passing it keeps the row's identity.
                _ = try await repository.save(scored, sourceID: stored.sourceID, externalID: workout.id.uuidString)
            }
            earlier.append((workout.end, load))
        }
        return seeded
    }

    private static func exercises(for sets: [WorkoutSet], library: ExerciseLibrary) -> [String: StrengthExercise] {
        Dictionary(
            Set(sets.map(\.exerciseID)).compactMap { id in library.exercise(id: id).map { (id, $0.strengthExercise) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The session's exercises with their sets ticked off, spread evenly over the workout.
    private static func entries(forSession index: Int, workout: Workout, library: ExerciseLibrary) -> [ExerciseEntry] {
        let lifts = sessions[index % sessions.count]
        let round = index / sessions.count
        let totalSets = lifts.reduce(0) { $0 + $1.sets }
        let spacing = workout.end.timeIntervalSince(workout.start) / Double(totalSets + 1)
        var done = 0
        return lifts.compactMap { lift in
            guard let exercise = library.exercise(id: lift.exerciseID) else { return nil }
            let raised = lift.baseKg * (1 + progressPerSession * Double(round))
            let weight = (raised / lift.stepKg).rounded() * lift.stepKg
            var entry = ExerciseEntry(exerciseID: exercise.id, name: exercise.name, exercise: exercise)
            entry.sets = (0..<lift.sets).map { setIndex in
                done += 1
                return SetDraft(
                    reps: 10 - setIndex + round % 2, weightKg: weight, rpe: 7.5 + 0.5 * Double(setIndex),
                    completedAt: workout.start.addingTimeInterval(spacing * Double(done))
                )
            }
            return entry
        }
    }
}
