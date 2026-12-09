import Foundation

/// The 0–21 strain scale (spec §7.6).
///
///     strain = scaleMax × ln(1 + load / k) / ln(1 + maxLoad / k),  clamped to 0...scaleMax
///
/// `load` is in TRIMP units. For a day it is all-day cardio TRIMP plus the TRIMP-equivalent of
/// every strength session (`MuscularLoad.trimpEquivalent`), added before the mapping so cardio
/// and strength share one scale. The logarithm makes the first units of load count most.
public enum Strain {
    public static func score(load: Double, config: ScoringConfig) -> Double {
        let settings = config.strain
        guard load.isFinite, load > 0 else { return 0 }
        let value = settings.scaleMax * log(1 + load / settings.k) / log(1 + settings.maxLoad / settings.k)
        return Statistics.clamp(value, 0, settings.scaleMax)
    }

    /// The load that gives a strain score: the inverse of `score`. Used for strain targets.
    public static func load(forScore score: Double, config: ScoringConfig) -> Double {
        let settings = config.strain
        let clamped = Statistics.clamp(score, 0, settings.scaleMax)
        return settings.k * (exp(clamped / settings.scaleMax * log(1 + settings.maxLoad / settings.k)) - 1)
    }
}
