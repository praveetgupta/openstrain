import CoreModels
import Foundation

/// Personal-record detection (spec §7.11): heaviest weight, best estimated one-rep max, most
/// reps at a given weight, and session volume per exercise.
public enum PersonalRecords {
    /// A record a workout set or matched for the first time.
    public struct Detection: Equatable, Sendable {
        public var record: PersonalRecord
        /// The value it beat. `nil` when the exercise (or, for reps, that weight) had no record
        /// yet: a first entry worth storing as the baseline but not worth celebrating.
        public var previousValue: Double?
    }

    /// The sets of one finished workout, any exercises.
    public struct Workout: Equatable, Sendable {
        public var sets: [WorkoutSet]
        /// Stored on the new records as `achievedAt`.
        public var endedAt: Date

        public init(sets: [WorkoutSet], endedAt: Date) {
            self.sets = sets
            self.endedAt = endedAt
        }
    }

    /// Records set by one workout.
    ///
    /// Only completed sets with repetitions count; warm-ups never do. A record must beat the
    /// stored one, not equal it. Weight and volume use the logged weight, so a bodyweight
    /// exercise without added weight has reps and one-rep-max records only. The one-rep-max
    /// estimate uses the weight actually moved (logged weight plus the share of body weight).
    ///
    /// - Parameter existing: the records stored so far; other exercises are ignored.
    public static func detect(
        in workout: Workout,
        exercises: [String: StrengthExercise],
        existing: [PersonalRecord],
        bodyweightKg: Double?,
        config: StrengthConfig
    ) -> [Detection] {
        let achievedAt = workout.endedAt
        let counted = workout.sets.filter { $0.completedAt != nil && !$0.setType.isWarmup && ($0.reps ?? 0) > 0 }
        let byExercise = Dictionary(grouping: counted, by: \.exerciseID)
        var detections: [Detection] = []
        for exerciseID in byExercise.keys.sorted() {
            guard let exercise = exercises[exerciseID], let exerciseSets = byExercise[exerciseID] else { continue }
            let stored = existing.filter { $0.exerciseID == exerciseID }
            var candidates: [PersonalRecord] = []

            func best(_ kind: PersonalRecordKind, _ value: (WorkoutSet) -> Double?) {
                let scored = exerciseSets.compactMap { set in value(set).map { (set, $0) } }.filter { $0.1 > 0 }
                guard let top = scored.max(by: { $0.1 < $1.1 }) else { return }
                candidates.append(PersonalRecord(
                    exerciseID: exerciseID, kind: kind, value: top.1, workoutSetID: top.0.id, achievedAt: achievedAt
                ))
            }
            best(.weight) { $0.weightKg }
            best(.e1rm) { set in
                let weight = exercise.effectiveWeightKg(loggedKg: set.weightKg, bodyweightKg: bodyweightKg)
                return OneRepMax.estimate(weightKg: weight, reps: set.reps ?? 0, config: config)
            }
            for (weight, group) in Dictionary(grouping: exerciseSets, by: { max(0, $0.weightKg ?? 0) }).sorted(by: { $0.key < $1.key }) {
                guard let top = group.max(by: { ($0.reps ?? 0) < ($1.reps ?? 0) }) else { continue }
                candidates.append(PersonalRecord(
                    exerciseID: exerciseID, kind: .repsAtWeight, value: Double(top.reps ?? 0), atWeightKg: weight,
                    workoutSetID: top.id, achievedAt: achievedAt
                ))
            }
            let volume = exerciseSets.reduce(0) { $0 + max(0, $1.weightKg ?? 0) * Double($1.reps ?? 0) }
            if volume > 0 {
                candidates.append(PersonalRecord(
                    exerciseID: exerciseID, kind: .volumeSession, value: volume, achievedAt: achievedAt
                ))
            }

            for candidate in candidates {
                let previous = stored
                    .filter { $0.kind == candidate.kind && $0.atWeightKg == candidate.atWeightKg }
                    .map(\.value)
                    .max()
                if previous.map({ candidate.value > $0 }) ?? true {
                    detections.append(Detection(record: candidate, previousValue: previous))
                }
            }
        }
        return detections
    }
}
