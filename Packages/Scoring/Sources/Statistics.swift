import Foundation

/// Small numeric helpers shared by the scoring functions.
enum Statistics {
    /// Median of the values. Nil when empty.
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Median absolute deviation from `center`. Nil when empty.
    static func medianAbsoluteDeviation(_ values: [Double], around center: Double) -> Double? {
        median(values.map { abs($0 - center) })
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}
