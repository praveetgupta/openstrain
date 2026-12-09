import CoreModels
import Foundation
import Storage

/// `TrainStore` on the app database.
struct LiveTrainStore: TrainStore {
    private let workouts: WorkoutRepository
    private let sources: SourceRepository
    private let profiles: ProfileRepository
    private let daily: DailyRepository

    init(database: AppDatabase) {
        workouts = WorkoutRepository(database)
        sources = SourceRepository(database)
        profiles = ProfileRepository(database)
        daily = DailyRepository(database)
    }

    func routines() async throws -> [Routine] {
        try await workouts.routines()
    }

    func save(_ routine: Routine) async throws {
        try await workouts.save(routine)
    }

    func deleteRoutine(id: UUID) async throws {
        try await workouts.deleteRoutine(id: id)
    }

    func completedSets(exerciseID: String, before: Date, limit: Int) async throws -> [WorkoutSet] {
        try await workouts.completedSets(exerciseID: exerciseID, before: before, limit: limit)
    }

    func strengthWorkouts(from: Date, to: Date) async throws -> [Workout] {
        try await workouts.workouts(startingFrom: from, to: to)
            .map(\.value)
            .filter(\.type.isStrength)
            .sorted { $0.start < $1.start }
    }

    func sets(workoutID: UUID) async throws -> [WorkoutSet] {
        try await workouts.sets(workoutID: workoutID)
    }

    func stimulus(from: Date, to: Date) async throws -> [MuscleStimulus] {
        try await workouts.stimulus(forWorkoutsStartingFrom: from, to: to)
    }

    func personalRecords(exerciseID: String) async throws -> [PersonalRecord] {
        try await workouts.personalRecords(exerciseID: exerciseID)
    }

    func recentPersonalRecords(limit: Int) async throws -> [PersonalRecord] {
        try await workouts.recentPersonalRecords(limit: limit)
    }

    /// Workouts logged in the app belong to the one "manual" source.
    func save(_ finished: FinishedWorkout) async throws {
        let source = try await sources.resolve(
            origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: finished.workout.end
        )
        _ = try await workouts.save(finished.workout, sourceID: source.id)
        try await workouts.save(finished.sets)
        try await workouts.replaceStimulus(workoutID: finished.workout.id, with: finished.stimulus)
        try await workouts.add(finished.newRecords)
    }

    func markSavedToHealth(_ workout: Workout, externalID: String) async throws {
        let source = try await sources.resolve(
            origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: workout.end
        )
        _ = try await workouts.save(workout, sourceID: source.id, externalID: externalID)
    }

    func deleteWorkout(id: UUID) async throws {
        try await workouts.deleteWorkout(id: id)
    }

    func setting(_ key: String) async throws -> String? {
        try await profiles.setting(key)
    }

    func setSetting(_ key: String, to value: String?) async throws {
        try await profiles.setSetting(key, to: value)
    }

    func profile() async throws -> UserProfile? {
        try await profiles.profile()
    }

    func recoveryPercent() async throws -> Int? {
        try await daily.latestSummary()?.metrics.recovery
    }
}
