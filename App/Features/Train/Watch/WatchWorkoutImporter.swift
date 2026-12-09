import CoreModels
import ExerciseLibrary
import Foundation

/// Stores a workout recorded on the watch: scores it like a workout logged on the phone
/// (muscular load, effective sets, records) and saves it with its sets.
enum WatchWorkoutImporter {
    enum Outcome: Equatable, Sendable {
        case saved
        /// The workout is already stored: WatchConnectivity may deliver a transfer twice.
        case alreadyStored
    }

    @discardableResult
    static func store(_ payload: WatchWorkoutPayload, environment: TrainEnvironment) async throws -> Outcome {
        let store = environment.store
        let workout = payload.workout
        let nearby = try await store.strengthWorkouts(
            from: workout.start.addingTimeInterval(-1), to: workout.start.addingTimeInterval(1)
        )
        guard !nearby.contains(where: { $0.id == workout.id }) else { return .alreadyStored }

        let entries = entries(for: payload, library: environment.library)
        let history = try await WorkoutScorer.history(
            exerciseIDs: Set(entries.map(\.exerciseID)), workoutID: workout.id, start: workout.start, end: workout.end,
            environment: environment
        )
        let scored = WorkoutScorer.score(workout: workout, entries: entries, history: history, config: environment.config)
        try await store.save(scored.finished)
        if let healthKitUUID = payload.healthKitUUID {
            try await store.markSavedToHealth(scored.finished.workout, externalID: healthKitUUID)
        }
        await environment.workoutsChanged()
        return .saved
    }

    /// The payload's sets grouped by exercise in the order each exercise first appears, as the
    /// scorer expects them. Sets that were never completed are dropped.
    static func entries(for payload: WatchWorkoutPayload, library: ExerciseLibrary) -> [ExerciseEntry] {
        var entries: [ExerciseEntry] = []
        for set in payload.sets.sorted(by: { $0.order < $1.order }) where set.completedAt != nil {
            let draft = SetDraft(
                id: set.id, type: set.setType, reps: set.reps, weightKg: set.weightKg,
                durationSeconds: set.durationSeconds, rpe: set.rpe, completedAt: set.completedAt
            )
            if let index = entries.firstIndex(where: { $0.exerciseID == set.exerciseID }) {
                entries[index].sets.append(draft)
            } else {
                let exercise = library.exercise(id: set.exerciseID)
                var entry = ExerciseEntry(exerciseID: set.exerciseID, name: exercise?.name ?? set.exerciseID, exercise: exercise)
                entry.sets = [draft]
                entries.append(entry)
            }
        }
        return entries
    }
}
