import CoreModels
import Foundation
import Scoring

enum StrengthSample {
    static let workoutID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA") ?? UUID()
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static let bench = StrengthExercise(
        id: "bench", primaryMuscles: [.chest], secondaryMuscles: [.triceps, .frontDelts]
    )
    static let dumbbellPress = StrengthExercise(
        id: "db_press", primaryMuscles: [.chest], secondaryMuscles: [.triceps, .frontDelts], loadCoefficient: 2
    )
    static let pullups = StrengthExercise(
        id: "pullups", primaryMuscles: [.lats], secondaryMuscles: [.biceps, .upperBack], isBodyweight: true,
        bodyweightFactor: 0.95
    )
    static let plank = StrengthExercise(
        id: "plank", primaryMuscles: [.abs], isBodyweight: true, bodyweightFactor: 0.6
    )
    static let curl = StrengthExercise(id: "curl", primaryMuscles: [.biceps], loadCoefficient: 0.6)
    static let exercises = Dictionary(
        uniqueKeysWithValues: [bench, dumbbellPress, pullups, plank, curl].map { ($0.id, $0) }
    )

    static func set(
        _ exercise: StrengthExercise,
        reps: Int? = nil,
        kg: Double? = nil,
        rpe: Double? = nil,
        rir: Int? = nil,
        type: SetType = .working,
        seconds: Double? = nil,
        completed: Bool = true
    ) -> WorkoutSet {
        WorkoutSet(
            workoutID: workoutID, exerciseID: exercise.id, order: 0, setType: type, reps: reps, weightKg: kg,
            durationSeconds: seconds, rpe: rpe, rir: rir, completedAt: completed ? start : nil
        )
    }
}

func isClose(_ actual: Double, _ expected: Double, tolerance: Double = 1e-9) -> Bool {
    abs(actual - expected) <= tolerance
}
