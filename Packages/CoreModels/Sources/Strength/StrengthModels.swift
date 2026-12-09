import Foundation

// Strength-training records. `exerciseID` is the stable identifier of an exercise in the
// bundled library (`ExerciseLibrary.LibraryExercise.id`).

public enum SetType: String, CaseIterable, Codable, Hashable, Sendable {
    case warmup, working, drop, failure, amrap

    /// Warm-up sets count at a reduced weight for muscular load and not at all for stimulus or PRs.
    public var isWarmup: Bool { self == .warmup }
}

public struct WorkoutSet: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var workoutID: UUID
    public var exerciseID: String
    /// Position in the workout, starting at 0.
    public var order: Int
    /// Sets that share a number are one superset or circuit.
    public var supersetGroup: Int?
    public var setType: SetType
    public var reps: Int?
    /// Logged weight in kilograms. For bodyweight exercises this is the added weight.
    public var weightKg: Double?
    public var durationSeconds: Double?
    public var distanceMeters: Double?
    /// Rate of perceived exertion, 1–10.
    public var rpe: Double?
    /// Reps in reserve.
    public var rir: Int?
    /// Rest taken after the set.
    public var restSeconds: Double?
    /// Nil until the set is ticked off.
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        workoutID: UUID,
        exerciseID: String,
        order: Int,
        supersetGroup: Int? = nil,
        setType: SetType = .working,
        reps: Int? = nil,
        weightKg: Double? = nil,
        durationSeconds: Double? = nil,
        distanceMeters: Double? = nil,
        rpe: Double? = nil,
        rir: Int? = nil,
        restSeconds: Double? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.workoutID = workoutID
        self.exerciseID = exerciseID
        self.order = order
        self.supersetGroup = supersetGroup
        self.setType = setType
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.rpe = rpe
        self.rir = rir
        self.restSeconds = restSeconds
        self.completedAt = completedAt
    }
}

public struct RoutineItem: Codable, Hashable, Sendable {
    public var order: Int
    public var exerciseID: String
    public var supersetGroup: Int?
    public var targetSets: Int
    public var targetRepsMin: Int?
    public var targetRepsMax: Int?
    public var targetRPE: Double?
    public var restSeconds: Double?

    public init(
        order: Int,
        exerciseID: String,
        supersetGroup: Int? = nil,
        targetSets: Int,
        targetRepsMin: Int? = nil,
        targetRepsMax: Int? = nil,
        targetRPE: Double? = nil,
        restSeconds: Double? = nil
    ) {
        self.order = order
        self.exerciseID = exerciseID
        self.supersetGroup = supersetGroup
        self.targetSets = targetSets
        self.targetRepsMin = targetRepsMin
        self.targetRepsMax = targetRepsMax
        self.targetRPE = targetRPE
        self.restSeconds = restSeconds
    }
}

public struct Routine: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var notes: String?
    /// Sorted by `order`.
    public var items: [RoutineItem]

    public init(id: UUID = UUID(), name: String, notes: String? = nil, items: [RoutineItem] = []) {
        self.id = id
        self.name = name
        self.notes = notes
        self.items = items
    }
}

public enum PersonalRecordKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// Best estimated one-rep max, kg.
    case e1rm
    /// Heaviest weight lifted, kg.
    case weight
    /// Most reps at a given weight.
    case repsAtWeight = "reps_at_weight"
    /// Highest volume (kg × reps) for the exercise in one session.
    case volumeSession = "volume_session"
}

public struct PersonalRecord: Codable, Hashable, Sendable {
    public var exerciseID: String
    public var kind: PersonalRecordKind
    public var value: Double
    /// For `.repsAtWeight`: the weight the reps were done at, kg.
    public var atWeightKg: Double?
    public var workoutSetID: UUID?
    public var achievedAt: Date

    public init(
        exerciseID: String,
        kind: PersonalRecordKind,
        value: Double,
        atWeightKg: Double? = nil,
        workoutSetID: UUID? = nil,
        achievedAt: Date
    ) {
        self.exerciseID = exerciseID
        self.kind = kind
        self.value = value
        self.atWeightKg = atWeightKg
        self.workoutSetID = workoutSetID
        self.achievedAt = achievedAt
    }
}

/// Effective sets a workout gave one muscle (spec §7.12). Cached per workout.
public struct MuscleStimulus: Codable, Hashable, Sendable {
    public var workoutID: UUID
    public var muscle: Muscle
    public var stimulus: Double

    public init(workoutID: UUID, muscle: Muscle, stimulus: Double) {
        self.workoutID = workoutID
        self.muscle = muscle
        self.stimulus = stimulus
    }
}

/// Estimated fatigue of one muscle on one day, 0 (fresh) to 1 (fatigued).
public struct MuscleFatigue: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var muscle: Muscle
    public var fatigue: Double

    public init(day: LocalDay, muscle: Muscle, fatigue: Double) {
        self.day = day
        self.muscle = muscle
        self.fatigue = fatigue
    }
}
