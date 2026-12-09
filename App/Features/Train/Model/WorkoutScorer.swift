import CoreModels
import ExerciseLibrary
import Foundation
import Scoring

/// What the summary screen shows after a workout.
struct WorkoutSummary: Equatable, Sendable, Identifiable {
    struct Suggestion: Equatable, Sendable, Identifiable {
        var exerciseID: String
        var name: String
        var suggestion: StrengthProgression.Suggestion

        var id: String { exerciseID }
    }

    var workout: Workout
    var exerciseNames: [String: String]
    var completedSets: Int
    /// Σ weight × reps of the working sets, kg.
    var volumeKg: Double
    var effectiveSets: [Muscle: Double]
    /// 1.0 is the user's typical session.
    var normalisedLoad: Double
    /// TRIMP units the session adds to Strain.
    var trimpEquivalent: Double
    /// Strain (0 to 21) of the session from its sets alone, before any heart rate is added.
    var strainFromSets: Double = 0
    /// Strain the daily scorer stored for the workout (sets plus heart rate), once it has run.
    var scoredStrain: Double?
    var usedDefaultBodyweight: Bool
    var records: [PersonalRecords.Detection]
    var suggestions: [Suggestion]

    var id: UUID { workout.id }

    /// Records that beat an earlier value. First entries are stored but not celebrated.
    var celebratedRecords: [PersonalRecords.Detection] {
        records.filter { $0.previousValue != nil }
    }
}

/// Turns a logged workout into what gets stored and what the summary shows. Pure: every input,
/// the clock included, is passed in.
enum WorkoutScorer {
    struct History: Equatable, Sendable {
        /// Raw loads of the strength sessions of the last 28 days.
        var earlierSessionLoads: [Double] = []
        /// Stored records of the exercises in this workout.
        var records: [PersonalRecord] = []
        /// Earlier sessions per exercise id, newest first, for the next-session suggestion.
        var sessionsByExercise: [String: [[WorkoutSet]]] = [:]
        var bodyweightKg: Double?
        var recoveryPercent: Int?
    }

    static let defaultRepRange = 8...12

    /// The stored sets of the entries: completed sets only, numbered in workout order.
    static func workoutSets(for entries: [ExerciseEntry], workoutID: UUID) -> [WorkoutSet] {
        var result: [WorkoutSet] = []
        for entry in entries where !entry.isSkipped {
            for set in entry.sets where set.isCompleted {
                result.append(WorkoutSet(
                    id: set.id, workoutID: workoutID, exerciseID: entry.exerciseID, order: result.count,
                    supersetGroup: entry.supersetGroup, setType: set.type, reps: set.reps, weightKg: set.weightKg,
                    durationSeconds: set.durationSeconds, rpe: set.rpe, restSeconds: entry.restSeconds,
                    completedAt: set.completedAt
                ))
            }
        }
        return result
    }

    static func score(
        workout: Workout, entries: [ExerciseEntry], history: History, config: StrengthConfig
    ) -> (finished: FinishedWorkout, summary: WorkoutSummary) {
        let sets = workoutSets(for: entries, workoutID: workout.id)
        let exercises = Dictionary(
            entries.compactMap { entry in entry.exercise.map { ($0.id, $0.strengthExercise) } },
            uniquingKeysWith: { first, _ in first }
        )
        let session = MuscularLoad.session(
            sets: sets, exercises: exercises, bodyweightKg: history.bodyweightKg, config: config
        )
        let normalised = MuscularLoad.normalised(
            sessionLoad: session.total, earlierSessionLoads: history.earlierSessionLoads, config: config
        )
        let effectiveSets = MuscleStimulusScoring.effectiveSets(sets: sets, exercises: exercises, config: config)
        let records = PersonalRecords.detect(
            in: PersonalRecords.Workout(sets: sets, endedAt: workout.end), exercises: exercises,
            existing: history.records, bodyweightKg: history.bodyweightKg, config: config
        )

        var scored = workout
        scored.muscularLoad = normalised
        let finished = FinishedWorkout(
            workout: scored,
            sets: sets,
            stimulus: Muscle.allCases.compactMap { muscle in
                effectiveSets[muscle].map { MuscleStimulus(workoutID: workout.id, muscle: muscle, stimulus: $0) }
            },
            newRecords: records.map(\.record)
        )
        let working = sets.filter { !$0.setType.isWarmup }
        let summary = WorkoutSummary(
            workout: scored,
            exerciseNames: Dictionary(entries.map { ($0.exerciseID, $0.name) }, uniquingKeysWith: { first, _ in first }),
            completedSets: sets.count,
            volumeKg: working.reduce(0) { $0 + max(0, $1.weightKg ?? 0) * Double($1.reps ?? 0) },
            effectiveSets: effectiveSets,
            normalisedLoad: normalised,
            trimpEquivalent: MuscularLoad.trimpEquivalent(normalisedLoad: normalised, config: config),
            usedDefaultBodyweight: session.usedDefaultBodyweight,
            records: records,
            suggestions: suggestions(entries: entries, sets: sets, history: history, config: config)
        )
        return (finished, summary)
    }

    private static func suggestions(
        entries: [ExerciseEntry], sets: [WorkoutSet], history: History, config: StrengthConfig
    ) -> [WorkoutSummary.Suggestion] {
        var seen: Set<String> = []
        var result: [WorkoutSummary.Suggestion] = []
        for entry in entries where !entry.isSkipped {
            guard let exercise = entry.exercise, seen.insert(exercise.id).inserted else { continue }
            let today = sets.filter { $0.exerciseID == exercise.id }
            let plan = StrengthProgression.Plan(
                exercise: exercise.strengthExercise,
                repRange: entry.repRange ?? defaultRepRange,
                targetSets: entry.targetSets ?? max(1, today.filter { !$0.setType.isWarmup }.count)
            )
            let sessions = [today] + (history.sessionsByExercise[exercise.id] ?? [])
            if let suggestion = StrengthProgression.suggestion(
                for: plan, recentSessions: sessions, recoveryPercent: history.recoveryPercent, config: config
            ) {
                result.append(WorkoutSummary.Suggestion(exerciseID: exercise.id, name: entry.name, suggestion: suggestion))
            }
        }
        return result
    }

    /// Groups sets (newest first, as the store returns them) into sessions, newest first, each
    /// in the order the sets were done.
    static func sessions(fromNewestFirst sets: [WorkoutSet]) -> [[WorkoutSet]] {
        var order: [UUID] = []
        var groups: [UUID: [WorkoutSet]] = [:]
        for set in sets {
            if groups[set.workoutID] == nil { order.append(set.workoutID) }
            groups[set.workoutID, default: []].append(set)
        }
        return order.map { (groups[$0] ?? []).sorted { $0.order < $1.order } }
    }
}
