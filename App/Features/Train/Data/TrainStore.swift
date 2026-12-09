import CoreModels
import Foundation

/// Everything a finished workout writes in one go.
struct FinishedWorkout: Equatable, Sendable {
    var workout: Workout
    var sets: [WorkoutSet]
    var stimulus: [MuscleStimulus]
    var newRecords: [PersonalRecord]
}

/// What the Train screens read and write. The live implementation sits on `Storage`; tests and
/// previews use an in-memory database behind the same protocol.
protocol TrainStore: Sendable {
    func routines() async throws -> [Routine]
    func save(_ routine: Routine) async throws
    func deleteRoutine(id: UUID) async throws

    /// Completed sets of one exercise before an instant, newest first.
    func completedSets(exerciseID: String, before: Date, limit: Int) async throws -> [WorkoutSet]
    /// Strength workouts that started in the interval, oldest first.
    func strengthWorkouts(from: Date, to: Date) async throws -> [Workout]
    func sets(workoutID: UUID) async throws -> [WorkoutSet]
    func stimulus(from: Date, to: Date) async throws -> [MuscleStimulus]
    func personalRecords(exerciseID: String) async throws -> [PersonalRecord]
    func recentPersonalRecords(limit: Int) async throws -> [PersonalRecord]

    func save(_ finished: FinishedWorkout) async throws
    /// Remembers the Apple Health workout a logged workout was saved as.
    func markSavedToHealth(_ workout: Workout, externalID: String) async throws
    func deleteWorkout(id: UUID) async throws

    /// A small value kept between launches, for example the weekly set target.
    func setting(_ key: String) async throws -> String?
    func setSetting(_ key: String, to value: String?) async throws

    func profile() async throws -> UserProfile?
    /// Today's Recovery percentage, when a score exists.
    func recoveryPercent() async throws -> Int?
}
