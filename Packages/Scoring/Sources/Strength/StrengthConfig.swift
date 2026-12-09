import CoreModels
import Foundation

/// Constants of strength scoring: the `strength` object of `Resources/ScoringConfig.json`.
///
/// Each property lists its allowed range. `validate()` enforces the ranges, and `decode` and
/// `bundled()` call it, so an out-of-range edit of the JSON fails the tests instead of shipping.
public struct StrengthConfig: Codable, Equatable, Sendable {
    public struct EffortAnchor: Codable, Equatable, Sendable {
        /// 1...10, strictly increasing from one anchor to the next.
        public var rpe: Double
        /// 0...1.5, never decreasing from one anchor to the next.
        public var factor: Double
    }

    /// Effort factor per set (spec §7.7): 1.0 at RPE 10, 0.85 at RPE 8, 0.7 at RPE 6 and below.
    public struct Effort: Codable, Equatable, Sendable {
        /// At least two anchors. Values between anchors are interpolated linearly; outside they are clamped.
        public var anchors: [EffortAnchor]
        /// Used when a set has neither RPE nor RIR. 0.5...1.
        public var missingRPEFactor: Double
    }

    public struct MuscularLoad: Codable, Equatable, Sendable {
        /// Warm-up sets count this fraction of their load. 0...1.
        public var warmupFactor: Double
        /// `L_ref`: TRIMP units a typical (median) strength session is worth. 20...150.
        public var referenceTRIMP: Double
        /// `λ`: weight of muscular load when it is added to cardio load. 0...2.
        public var lambda: Double
        /// Window of earlier sessions the median is taken over. 7...90 days.
        public var medianWindowDays: Int
        /// With fewer earlier sessions than this, a session counts as typical (1.0). 1...10.
        public var minSessionsForMedian: Int
        /// Bounds of the normalised load, so one odd session cannot dominate. 0...1 and 1...5.
        public var minNormalisedLoad: Double
        public var maxNormalisedLoad: Double
        /// Strength workouts without logged sets: TRIMP units per minute at heart-rate reserve 1.0. 0...2.
        public var estimatedLoadPerMinuteOfHRReserve: Double
        /// Body weight assumed for bodyweight exercises when the profile has none. 30...200 kg.
        public var defaultBodyweightKg: Double
    }

    /// Effective sets per working set (spec §7.12).
    public struct Stimulus: Codable, Equatable, Sendable {
        /// 0.5...1.5.
        public var primaryFactor: Double
        /// 0...1 and not above `primaryFactor`.
        public var secondaryFactor: Double
    }

    /// Muscle freshness (spec §7.12): stimulus decays with a time constant per muscle size.
    public struct Freshness: Codable, Equatable, Sendable {
        /// 6...168 hours, and not above `tauHoursLarge`.
        public var tauHoursSmall: Double
        /// 6...168 hours.
        public var tauHoursLarge: Double
        /// Muscles that recover with `tauHoursLarge`; every other muscle uses `tauHoursSmall`.
        public var largeMuscles: [Muscle]
        /// Recovery below this percentage slows muscle recovery. 0...100.
        public var lowRecoveryBelow: Int
        /// Both time constants are multiplied by this when Recovery is low. 1...2.
        public var lowRecoveryTauFactor: Double
        /// Decayed effective sets that count as fully fatigued (1.0). 1...30.
        public var saturationSets: Double
        /// Fatigue from which a muscle shows as recovering, then as fatigued. 0 < recovering < fatigued ≤ 1.
        public var recoveringFrom: Double
        public var fatiguedFrom: Double
    }

    /// One-rep-max estimate and next-session suggestion (spec §7.11).
    public struct Progression: Codable, Equatable, Sendable {
        /// `epley`: w × (1 + reps / 30). `brzycki`: w × 36 / (37 − reps) up to `brzyckiMaxReps`, Epley above.
        public var e1rmFormula: OneRepMaxFormula
        /// Sets with more reps give no estimate. 5...20.
        public var e1rmMaxReps: Int
        /// 2...12 and not above `e1rmMaxReps`.
        public var brzyckiMaxReps: Int
        /// Smallest weight step per exercise class. Each 0.25...20 kg.
        public var incrementCompoundUpperKg: Double
        public var incrementCompoundLowerKg: Double
        public var incrementIsolationKg: Double
        /// A compound exercise whose first primary muscle is in this list uses the lower-body step.
        public var lowerBodyMuscles: [Muscle]
        /// Sets at the top of the rep range must be at or below this RPE to earn an increase. 6...10.
        public var topOfRangeMaxRPE: Double
        /// Sessions in a row below the rep range before a deload. 2...5.
        public var missedSessionsBeforeDeload: Int
        /// Weight taken off by a deload. 0.05...0.3.
        public var deloadFraction: Double
        /// Recovery below this percentage turns an increase into a hold. 0...100.
        public var holdWhenRecoveryBelow: Int
    }

    public var effort: Effort
    public var muscularLoad: MuscularLoad
    public var stimulus: Stimulus
    public var freshness: Freshness
    public var progression: Progression

    public enum ConfigError: Error, Equatable {
        case bundledConfigMissing
        case outOfRange(String)
    }

    /// Reads the `strength` object out of the JSON of `ScoringConfig.json` and validates it.
    public static func decode(fromScoringConfig data: Data) throws -> StrengthConfig {
        struct File: Decodable {
            let strength: StrengthConfig
        }
        let config = try JSONDecoder().decode(File.self, from: data).strength
        try config.validate()
        return config
    }

    /// The config shipped inside the app.
    public static func bundled() throws -> StrengthConfig {
        guard let url = Bundle.module.url(forResource: "ScoringConfig", withExtension: "json") else {
            throw ConfigError.bundledConfigMissing
        }
        return try decode(fromScoringConfig: Data(contentsOf: url))
    }

    public func validate() throws {
        func check(_ condition: Bool, _ name: String) throws {
            if !condition { throw ConfigError.outOfRange(name) }
        }
        let anchors = effort.anchors
        try check(anchors.count >= 2, "effort.anchors")
        try check(anchors.allSatisfy { (1...10).contains($0.rpe) && (0...1.5).contains($0.factor) }, "effort.anchors")
        try check(zip(anchors, anchors.dropFirst()).allSatisfy { $0.rpe < $1.rpe && $0.factor <= $1.factor }, "effort.anchors")
        try check((0.5...1).contains(effort.missingRPEFactor), "effort.missingRPEFactor")

        let load = muscularLoad
        try check((0...1).contains(load.warmupFactor), "muscularLoad.warmupFactor")
        try check((20...150).contains(load.referenceTRIMP), "muscularLoad.referenceTRIMP")
        try check((0...2).contains(load.lambda), "muscularLoad.lambda")
        try check((7...90).contains(load.medianWindowDays), "muscularLoad.medianWindowDays")
        try check((1...10).contains(load.minSessionsForMedian), "muscularLoad.minSessionsForMedian")
        try check((0...1).contains(load.minNormalisedLoad), "muscularLoad.minNormalisedLoad")
        try check((1...5).contains(load.maxNormalisedLoad), "muscularLoad.maxNormalisedLoad")
        try check((0...2).contains(load.estimatedLoadPerMinuteOfHRReserve), "muscularLoad.estimatedLoadPerMinuteOfHRReserve")
        try check((30...200).contains(load.defaultBodyweightKg), "muscularLoad.defaultBodyweightKg")

        try check((0.5...1.5).contains(stimulus.primaryFactor), "stimulus.primaryFactor")
        try check((0...1).contains(stimulus.secondaryFactor), "stimulus.secondaryFactor")
        try check(stimulus.secondaryFactor <= stimulus.primaryFactor, "stimulus.secondaryFactor")

        let fresh = freshness
        try check((6...168).contains(fresh.tauHoursSmall), "freshness.tauHoursSmall")
        try check((6...168).contains(fresh.tauHoursLarge), "freshness.tauHoursLarge")
        try check(fresh.tauHoursSmall <= fresh.tauHoursLarge, "freshness.tauHoursSmall")
        try check((0...100).contains(fresh.lowRecoveryBelow), "freshness.lowRecoveryBelow")
        try check((1...2).contains(fresh.lowRecoveryTauFactor), "freshness.lowRecoveryTauFactor")
        try check((1...30).contains(fresh.saturationSets), "freshness.saturationSets")
        try check(fresh.recoveringFrom > 0 && fresh.recoveringFrom < fresh.fatiguedFrom, "freshness.recoveringFrom")
        try check(fresh.fatiguedFrom <= 1, "freshness.fatiguedFrom")

        let prog = progression
        try check((5...20).contains(prog.e1rmMaxReps), "progression.e1rmMaxReps")
        try check((2...12).contains(prog.brzyckiMaxReps) && prog.brzyckiMaxReps <= prog.e1rmMaxReps, "progression.brzyckiMaxReps")
        let steps = [prog.incrementCompoundUpperKg, prog.incrementCompoundLowerKg, prog.incrementIsolationKg]
        try check(steps.allSatisfy { (0.25...20).contains($0) }, "progression.increments")
        try check((6...10).contains(prog.topOfRangeMaxRPE), "progression.topOfRangeMaxRPE")
        try check((2...5).contains(prog.missedSessionsBeforeDeload), "progression.missedSessionsBeforeDeload")
        try check((0.05...0.3).contains(prog.deloadFraction), "progression.deloadFraction")
        try check((0...100).contains(prog.holdWhenRecoveryBelow), "progression.holdWhenRecoveryBelow")
    }
}
