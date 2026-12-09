import CoreModels
import Foundation
import Observation
import Scoring

/// One past session of an exercise.
struct ExerciseSession: Equatable, Identifiable, Sendable {
    var workoutID: UUID
    var date: Date
    /// Working sets in the order they were done.
    var sets: [WorkoutSet]
    /// Best estimated one-rep max of the session, when any set allows an estimate.
    var bestE1RM: Double?
    /// Σ weight × reps of the working sets, kg.
    var volumeKg: Double

    var id: UUID { workoutID }
}

enum ExerciseHistory {
    /// Sessions, newest first, from the store's newest-first completed sets. Warm-ups are left out.
    static func sessions(fromNewestFirst sets: [WorkoutSet], config: StrengthConfig) -> [ExerciseSession] {
        WorkoutScorer.sessions(fromNewestFirst: sets).compactMap { session in
            let working = session.filter { !$0.setType.isWarmup }
            guard let date = session.compactMap(\.completedAt).max(), let workoutID = session.first?.workoutID,
                  !working.isEmpty else { return nil }
            let estimates = working.compactMap { set -> Double? in
                guard let weight = set.weightKg, let reps = set.reps else { return nil }
                return OneRepMax.estimate(weightKg: weight, reps: reps, config: config)
            }
            return ExerciseSession(
                workoutID: workoutID, date: date, sets: working, bestE1RM: estimates.max(),
                volumeKg: working.reduce(0) { $0 + max(0, $1.weightKg ?? 0) * Double($1.reps ?? 0) }
            )
        }
    }

    /// The best stored record per kind. "Most reps at a weight" keeps the one at the heaviest weight.
    static func bestRecords(_ records: [PersonalRecord]) -> [PersonalRecord] {
        PersonalRecordKind.allCases.compactMap { kind in
            let ofKind = records.filter { $0.kind == kind }
            if kind == .repsAtWeight {
                return ofKind.max { ($0.atWeightKg ?? 0, $0.value) < ($1.atWeightKg ?? 0, $1.value) }
            }
            return ofKind.max { $0.value < $1.value }
        }
    }
}

/// One exercise: what it trains, how it has gone, and its records.
@MainActor
@Observable
final class ExerciseDetailModel {
    private static let setLimit = 600

    private(set) var sessions: [ExerciseSession] = []
    private(set) var records: [PersonalRecord] = []
    private(set) var unit = WeightUnit.kilograms
    private(set) var failed = false

    let exerciseID: String
    private let environment: TrainEnvironment

    init(exerciseID: String, environment: TrainEnvironment) {
        self.exerciseID = exerciseID
        self.environment = environment
    }

    /// Sessions with an estimate, oldest first, for the trend chart.
    var trend: [ExerciseSession] {
        sessions.filter { $0.bestE1RM != nil }.reversed()
    }

    func reload() async {
        let store = environment.store
        do {
            let sets = try await store.completedSets(
                exerciseID: exerciseID, before: environment.now().addingTimeInterval(1), limit: Self.setLimit
            )
            sessions = ExerciseHistory.sessions(fromNewestFirst: sets, config: environment.config)
            records = ExerciseHistory.bestRecords(try await store.personalRecords(exerciseID: exerciseID))
            unit = WeightUnit(try await store.profile()?.units ?? .metric)
            failed = false
        } catch {
            AppIdentity.logger("train").error("Loading an exercise failed: \(String(describing: error))")
            failed = true
        }
    }
}
