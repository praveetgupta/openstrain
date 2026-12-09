import CoreModels

/// What strength scoring needs to know about an exercise.
///
/// The caller builds it from the exercise library (`LibraryExercise` has the same fields), so
/// `Scoring` stays free of that dependency and of bundled data.
public struct StrengthExercise: Codable, Hashable, Sendable {
    public var id: String
    public var primaryMuscles: [Muscle]
    public var secondaryMuscles: [Muscle]
    /// Relative demand per logged kg × rep. 0 for stretching and cardio.
    public var loadCoefficient: Double
    /// Body weight is part of the resistance.
    public var isBodyweight: Bool
    /// Fraction of body weight moved, when `isBodyweight`.
    public var bodyweightFactor: Double
    /// Multi-joint movement. Decides the weight step of a progression.
    public var isCompound: Bool

    public init(
        id: String,
        primaryMuscles: [Muscle],
        secondaryMuscles: [Muscle] = [],
        loadCoefficient: Double = 1,
        isBodyweight: Bool = false,
        bodyweightFactor: Double = 0,
        isCompound: Bool = true
    ) {
        self.id = id
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.loadCoefficient = loadCoefficient
        self.isBodyweight = isBodyweight
        self.bodyweightFactor = bodyweightFactor
        self.isCompound = isCompound
    }

    /// Weight the muscles move in a set: the logged weight, plus the share of body weight for
    /// bodyweight exercises (0 when the body weight is unknown).
    public func effectiveWeightKg(loggedKg: Double?, bodyweightKg: Double?) -> Double {
        max(0, loggedKg ?? 0) + (isBodyweight ? (bodyweightKg ?? 0) * bodyweightFactor : 0)
    }
}

/// Effort factor of a set (spec §7.7).
public enum StrengthEffort {
    /// 1.0 at RPE 10, 0.85 at RPE 8, 0.7 at RPE 6 and below, linear in between.
    /// Without an RPE, reps in reserve are read as RPE = 10 − RIR. With neither, the set counts
    /// `missingRPEFactor` (0.85).
    public static func factor(rpe: Double?, rir: Int?, config: StrengthConfig) -> Double {
        guard let rpe = rpe ?? rir.map({ 10 - Double($0) }) else {
            return config.effort.missingRPEFactor
        }
        let anchors = config.effort.anchors
        guard let first = anchors.first, let last = anchors.last else {
            return config.effort.missingRPEFactor
        }
        if rpe <= first.rpe { return first.factor }
        if rpe >= last.rpe { return last.factor }
        for (lower, upper) in zip(anchors, anchors.dropFirst()) where rpe <= upper.rpe {
            let share = (rpe - lower.rpe) / (upper.rpe - lower.rpe)
            return lower.factor + share * (upper.factor - lower.factor)
        }
        return last.factor
    }

    public static func factor(for set: WorkoutSet, config: StrengthConfig) -> Double {
        factor(rpe: set.rpe, rir: set.rir, config: config)
    }
}
