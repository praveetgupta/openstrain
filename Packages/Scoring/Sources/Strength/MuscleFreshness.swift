import CoreModels
import Foundation

/// Effective sets per muscle and the freshness estimate built on them (spec §7.12).
public enum MuscleStimulusScoring {
    /// Effective sets of a workout: each completed working set gives its primary muscles
    /// `1.0 × effortFactor` and its secondary muscles `0.5 × effortFactor`. Warm-up sets give none.
    /// Sets of exercises missing from `exercises` are ignored.
    public static func effectiveSets(
        sets: [WorkoutSet], exercises: [String: StrengthExercise], config: StrengthConfig
    ) -> [Muscle: Double] {
        var result: [Muscle: Double] = [:]
        for set in sets where set.completedAt != nil && !set.setType.isWarmup {
            guard let exercise = exercises[set.exerciseID] else { continue }
            let effort = StrengthEffort.factor(for: set, config: config)
            for muscle in exercise.primaryMuscles {
                result[muscle, default: 0] += config.stimulus.primaryFactor * effort
            }
            for muscle in exercise.secondaryMuscles where !exercise.primaryMuscles.contains(muscle) {
                result[muscle, default: 0] += config.stimulus.secondaryFactor * effort
            }
        }
        return result
    }
}

/// How ready a muscle looks. An estimate from logged sets, not a measurement.
public enum MuscleFreshnessState: String, CaseIterable, Codable, Sendable {
    case fresh, recovering, fatigued
}

public enum MuscleFreshness {
    /// Stimulus of one past workout.
    public struct Dose: Equatable, Sendable {
        /// When the workout ended.
        public var at: Date
        public var effectiveSets: [Muscle: Double]

        public init(at: Date, effectiveSets: [Muscle: Double]) {
            self.at = at
            self.effectiveSets = effectiveSets
        }
    }

    /// Time constant of a muscle in hours: 60 for large muscles, 36 for the others, both × 1.2
    /// while Recovery is below 34 %.
    public static func tauHours(for muscle: Muscle, recoveryPercent: Int?, config: StrengthConfig) -> Double {
        let base = config.freshness.largeMuscles.contains(muscle)
            ? config.freshness.tauHoursLarge
            : config.freshness.tauHoursSmall
        let isLowRecovery = recoveryPercent.map { $0 < config.freshness.lowRecoveryBelow } ?? false
        return isLowRecovery ? base * config.freshness.lowRecoveryTauFactor : base
    }

    /// Fatigue per muscle at `now`, 0 (fresh) to 1 (fatigued), for every muscle of the taxonomy.
    ///
    /// `Σ effectiveSets × e^(−Δt / τ)` over the past workouts, divided by `saturationSets` and
    /// capped at 1. Workouts after `now` are ignored.
    public static func fatigue(
        doses: [Dose], now: Date, recoveryPercent: Int?, config: StrengthConfig
    ) -> [Muscle: Double] {
        var result: [Muscle: Double] = [:]
        for muscle in Muscle.allCases {
            let tauSeconds = tauHours(for: muscle, recoveryPercent: recoveryPercent, config: config) * 3600
            var decayed = 0.0
            for dose in doses {
                let elapsed = now.timeIntervalSince(dose.at)
                guard elapsed >= 0, let sets = dose.effectiveSets[muscle], sets > 0 else { continue }
                decayed += sets * exp(-elapsed / tauSeconds)
            }
            result[muscle] = min(1, decayed / config.freshness.saturationSets)
        }
        return result
    }

    public static func state(fatigue: Double, config: StrengthConfig) -> MuscleFreshnessState {
        if fatigue >= config.freshness.fatiguedFrom { return .fatigued }
        return fatigue >= config.freshness.recoveringFrom ? .recovering : .fresh
    }
}
