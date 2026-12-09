import CoreModels

/// Next-session suggestion by double progression (spec §7.11).
public enum StrengthProgression {
    public enum Action: String, Codable, Sendable {
        /// Every working set reached the top of the rep range at a manageable effort: add weight.
        case increase
        /// Keep the weight and aim for more reps.
        case `repeat`
        /// Several sessions in a row fell below the rep range: take weight off.
        case deload
        /// An increase was earned, but Recovery is red today: same weight, one set fewer.
        case hold
    }

    /// What the routine plans for one exercise.
    public struct Plan: Equatable, Sendable {
        public var exercise: StrengthExercise
        /// Target reps.
        public var repRange: ClosedRange<Int>
        /// Working sets planned.
        public var targetSets: Int

        public init(exercise: StrengthExercise, repRange: ClosedRange<Int>, targetSets: Int) {
            self.exercise = exercise
            self.repRange = repRange
            self.targetSets = targetSets
        }
    }

    public struct Suggestion: Equatable, Sendable {
        public var action: Action
        public var weightKg: Double
        public var sets: Int
        public var repRange: ClosedRange<Int>
    }

    /// The weight step of an exercise: 1 kg for isolation work, 5 kg for lower-body compounds,
    /// 2.5 kg for other compounds.
    public static func increment(for exercise: StrengthExercise, config: StrengthConfig) -> Double {
        let settings = config.progression
        guard exercise.isCompound else { return settings.incrementIsolationKg }
        let isLowerBody = exercise.primaryMuscles.first.map(settings.lowerBodyMuscles.contains) ?? false
        return isLowerBody ? settings.incrementCompoundLowerKg : settings.incrementCompoundUpperKg
    }

    /// Suggests the next session of one exercise from its recent sessions.
    ///
    /// - Parameters:
    ///   - recentSessions: this exercise's sets per session, newest first. Only completed,
    ///     non-warm-up sets with repetitions are looked at. The weight worked with is the
    ///     heaviest of the newest session.
    ///   - recoveryPercent: today's Recovery, if known.
    /// - Returns: `nil` when the newest session has no usable set.
    ///
    /// Rules, in this order:
    /// 1. A set below the bottom of the range: repeat; after `missedSessionsBeforeDeload` (2)
    ///    such sessions in a row, deload 10 %, rounded down to the exercise's step.
    /// 2. Every set at the top of the range at RPE ≤ 8 (sets without RPE or RIR count as
    ///    manageable): add one step, or hold when Recovery is below 34 %.
    /// 3. Otherwise repeat.
    public static func suggestion(
        for plan: Plan, recentSessions: [[WorkoutSet]], recoveryPercent: Int?, config: StrengthConfig
    ) -> Suggestion? {
        let settings = config.progression
        let repRange = plan.repRange
        let sessions = recentSessions.map { session in
            session.filter { $0.completedAt != nil && !$0.setType.isWarmup && ($0.reps ?? 0) > 0 }
        }
        guard let latest = sessions.first, !latest.isEmpty else { return nil }
        let weight = latest.map { max(0, $0.weightKg ?? 0) }.max() ?? 0
        let step = increment(for: plan.exercise, config: config)
        let sets = max(1, plan.targetSets)

        func missed(_ session: [WorkoutSet]) -> Bool {
            !session.isEmpty && session.contains { ($0.reps ?? 0) < repRange.lowerBound }
        }
        if missed(latest) {
            let missedInARow = sessions.prefix { missed($0) }.count
            guard missedInARow >= settings.missedSessionsBeforeDeload else {
                return Suggestion(action: .repeat, weightKg: weight, sets: sets, repRange: repRange)
            }
            let steps = (weight * (1 - settings.deloadFraction) / step + 1e-9).rounded(.down)
            let lighter = steps * step
            return Suggestion(action: .deload, weightKg: max(0, lighter), sets: sets, repRange: repRange)
        }

        let earnedIncrease = latest.allSatisfy { set in
            let rpe = set.rpe ?? set.rir.map { 10 - Double($0) }
            return (set.reps ?? 0) >= repRange.upperBound && (rpe ?? 0) <= settings.topOfRangeMaxRPE
        }
        guard earnedIncrease else {
            return Suggestion(action: .repeat, weightKg: weight, sets: sets, repRange: repRange)
        }
        if let recoveryPercent, recoveryPercent < settings.holdWhenRecoveryBelow {
            return Suggestion(action: .hold, weightKg: weight, sets: max(1, sets - 1), repRange: repRange)
        }
        return Suggestion(action: .increase, weightKg: weight + step, sets: sets, repRange: repRange)
    }
}
