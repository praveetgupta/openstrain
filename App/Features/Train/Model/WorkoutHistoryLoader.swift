import CoreModels
import Foundation
import Scoring

extension WorkoutScorer {
    /// How many earlier sets per exercise are read for "last time" and the progression rules.
    static let historySetLimit = 60

    /// What scoring a workout needs from the store: records and earlier sessions of its
    /// exercises, the loads of the strength sessions in the median window, bodyweight, Recovery.
    ///
    /// - Parameter knownSessions: earlier sessions already read, by exercise id; the rest are
    ///   read from the store.
    static func history(
        exerciseIDs: Set<String>, workoutID: UUID, start: Date, end: Date, environment: TrainEnvironment,
        knownSessions: [String: [[WorkoutSet]]] = [:]
    ) async throws -> History {
        let store = environment.store
        let config = environment.config
        var result = History()
        for exerciseID in exerciseIDs.sorted() {
            result.records += try await store.personalRecords(exerciseID: exerciseID)
            if let known = knownSessions[exerciseID] {
                result.sessionsByExercise[exerciseID] = known
            } else {
                let sets = try await store.completedSets(exerciseID: exerciseID, before: start, limit: historySetLimit)
                result.sessionsByExercise[exerciseID] = sessions(fromNewestFirst: sets)
            }
        }
        result.bodyweightKg = try await store.profile()?.weightKg
        result.recoveryPercent = try await store.recoveryPercent()

        let windowStart = end.addingTimeInterval(-Double(config.muscularLoad.medianWindowDays) * 86_400)
        for earlier in try await store.strengthWorkouts(from: windowStart, to: start) where earlier.id != workoutID {
            let sets = try await store.sets(workoutID: earlier.id)
            let exercises = Dictionary(
                Set(sets.map(\.exerciseID)).compactMap { id in
                    environment.library.exercise(id: id).map { (id, $0.strengthExercise) }
                },
                uniquingKeysWith: { first, _ in first }
            )
            result.earlierSessionLoads.append(
                MuscularLoad.session(sets: sets, exercises: exercises, bodyweightKg: result.bodyweightKg, config: config).total
            )
        }
        return result
    }
}
