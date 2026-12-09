import CoreModels

/// Muscular load of strength training (spec §7.7).
///
/// This is a heuristic built from logged sets. It is not WHOOP's biomechanical model and makes
/// no claim to match it. It exists so that a strength session earns Strain even at a low heart rate.
public enum MuscularLoad {
    /// Raw load of one session and where it came from.
    public struct Session: Equatable, Sendable {
        /// Σ set load, in kg × reps weighted by exercise and effort. Only comparable to the same user's other sessions.
        public var total: Double
        /// Load per exercise id, for the "How this is calculated" sheet.
        public var perExercise: [String: Double]
        public var countedSets: Int
        /// Completed sets that added nothing: unknown exercise, or no repetitions (timed sets).
        public var skippedSets: Int
        /// A bodyweight exercise was scored with the default body weight because none was given.
        public var usedDefaultBodyweight: Bool
    }

    /// `reps × effectiveWeight × loadCoefficient × effortFactor`, × `warmupFactor` for warm-up sets.
    ///
    /// Effective weight is the logged weight, plus `bodyweight × bodyweightFactor` for bodyweight
    /// exercises. A set without repetitions (a timed hold) has no load.
    public static func setLoad(
        _ set: WorkoutSet, exercise: StrengthExercise, bodyweightKg: Double?, config: StrengthConfig
    ) -> Double {
        guard let reps = set.reps, reps > 0 else { return 0 }
        var weight = max(0, set.weightKg ?? 0)
        if exercise.isBodyweight {
            weight += (bodyweightKg ?? config.muscularLoad.defaultBodyweightKg) * exercise.bodyweightFactor
        }
        let warmup = set.setType.isWarmup ? config.muscularLoad.warmupFactor : 1
        return Double(reps) * weight * exercise.loadCoefficient * StrengthEffort.factor(for: set, config: config) * warmup
    }

    /// Sums the load of the completed sets (`completedAt != nil`).
    public static func session(
        sets: [WorkoutSet], exercises: [String: StrengthExercise], bodyweightKg: Double?, config: StrengthConfig
    ) -> Session {
        var result = Session(total: 0, perExercise: [:], countedSets: 0, skippedSets: 0, usedDefaultBodyweight: false)
        for set in sets where set.completedAt != nil {
            guard let exercise = exercises[set.exerciseID] else {
                result.skippedSets += 1
                continue
            }
            let load = setLoad(set, exercise: exercise, bodyweightKg: bodyweightKg, config: config)
            guard load > 0 else {
                result.skippedSets += 1
                continue
            }
            result.total += load
            result.perExercise[set.exerciseID, default: 0] += load
            result.countedSets += 1
            if exercise.isBodyweight, bodyweightKg == nil { result.usedDefaultBodyweight = true }
        }
        return result
    }

    /// Session load relative to the user's own median session (= 1.0).
    ///
    /// - Parameter earlierSessionLoads: raw loads of the strength sessions in the
    ///   `medianWindowDays` (28) before this one. Zero loads are ignored.
    /// With fewer than `minSessionsForMedian` earlier sessions a session with any load counts as
    /// typical (1.0). The result is clamped to `minNormalisedLoad...maxNormalisedLoad`; a session
    /// without load is 0.
    public static func normalised(sessionLoad: Double, earlierSessionLoads: [Double], config: StrengthConfig) -> Double {
        guard sessionLoad > 0 else { return 0 }
        let earlier = earlierSessionLoads.filter { $0 > 0 }.sorted()
        guard earlier.count >= config.muscularLoad.minSessionsForMedian else { return 1 }
        let middle = earlier.count / 2
        let median = earlier.count.isMultiple(of: 2) ? (earlier[middle - 1] + earlier[middle]) / 2 : earlier[middle]
        return min(max(sessionLoad / median, config.muscularLoad.minNormalisedLoad), config.muscularLoad.maxNormalisedLoad)
    }

    /// `λ × normalisedLoad × L_ref`: the TRIMP units to add to cardio load before the Strain log
    /// mapping, so total Strain stays on the 0–21 scale.
    public static func trimpEquivalent(normalisedLoad: Double, config: StrengthConfig) -> Double {
        config.muscularLoad.lambda * max(0, normalisedLoad) * config.muscularLoad.referenceTRIMP
    }

    /// For a strength workout without logged sets (auto-detected): `minutes × average heart-rate
    /// reserve × 0.6`, in TRIMP units. The caller flags the result as estimated.
    public static func estimatedTrimpEquivalent(
        durationMinutes: Double, averageHRReserve: Double, config: StrengthConfig
    ) -> Double {
        max(0, durationMinutes) * min(max(averageHRReserve, 0), 1) * config.muscularLoad.estimatedLoadPerMinuteOfHRReserve
    }
}
