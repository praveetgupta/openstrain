public enum OneRepMaxFormula: String, Codable, Sendable {
    case epley, brzycki
}

/// Estimated one-rep max (spec §7.11).
public enum OneRepMax {
    /// Epley `w × (1 + reps / 30)` for 2 to `e1rmMaxReps` (12) reps; Brzycki `w × 36 / (37 − reps)`
    /// up to `brzyckiMaxReps` when the config asks for it.
    ///
    /// A single rep is the lift itself, so it returns the weight unchanged rather than Epley's
    /// 3 % mark-up. Returns `nil` without weight or reps, or above the rep limit, where the
    /// estimate is too loose to rank lifts.
    public static func estimate(weightKg: Double, reps: Int, config: StrengthConfig) -> Double? {
        let settings = config.progression
        guard weightKg > 0, reps >= 1, reps <= settings.e1rmMaxReps else { return nil }
        if reps == 1 { return weightKg }
        if settings.e1rmFormula == .brzycki, reps <= settings.brzyckiMaxReps {
            return weightKg * 36 / (37 - Double(reps))
        }
        return weightKg * (1 + Double(reps) / 30)
    }
}
