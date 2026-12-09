import Foundation

/// SplitMix64: a small deterministic generator, so sample data is identical on every platform
/// and in every run for a given seed.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// Uniform in 0..<1.
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    mutating func uniform(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * unit()
    }

    /// Normally distributed (Box–Muller).
    mutating func normal(mean: Double = 0, sd: Double = 1) -> Double {
        let first = max(unit(), 1e-12)
        let second = unit()
        return mean + sd * (-2 * log(first)).squareRoot() * cos(2 * .pi * second)
    }

    mutating func chance(_ probability: Double) -> Bool {
        unit() < probability
    }
}
