import CoreModels
import Foundation

/// The resting heart rate of one night and how it was obtained.
public struct RestingHRResult: Hashable, Sendable {
    public let bpm: Double
    public let method: RestingHeartRateMethod
    /// When the lowest window started. Nil for a device value.
    public let at: Date?
}

/// Resting heart rate (spec §7.3): the lowest `windowSeconds` rolling mean of heart rate during
/// the main sleep. Falls back to the value the device reports when the night has too few samples.
public enum RestingHR {
    public static func compute(
        sleep: SleepSession,
        heartRate: [HeartRateSample],
        deviceValue: Double?,
        config: ScoringConfig
    ) -> RestingHRResult? {
        if let lowest = lowestRollingMean(heartRate, from: sleep.start, to: sleep.end, config: config) {
            return RestingHRResult(bpm: lowest.bpm, method: .overnightLowest, at: lowest.at)
        }
        guard let deviceValue, deviceValue >= config.restingHR.minBPM, deviceValue <= config.restingHR.maxBPM else { return nil }
        return RestingHRResult(bpm: deviceValue, method: .device, at: nil)
    }

    /// Lowest mean over the windows of `windowSeconds` inside `from...to` that start at a sample,
    /// and the window that ends at `to`. Windows with fewer than `minSamplesPerWindow` samples do
    /// not count.
    static func lowestRollingMean(
        _ samples: [HeartRateSample],
        from: Date,
        to: Date,
        config: ScoringConfig
    ) -> (bpm: Double, at: Date)? {
        let settings = config.restingHR
        let night = samples
            .filter { $0.timestamp >= from && $0.timestamp <= to && $0.bpm >= settings.minBPM && $0.bpm <= settings.maxBPM }
            .sorted { $0.timestamp < $1.timestamp }
        guard !night.isEmpty else { return nil }

        var best: (bpm: Double, at: Date)?
        func consider(sum: Double, count: Int, at start: Date) {
            guard count >= settings.minSamplesPerWindow else { return }
            let mean = sum / Double(count)
            if mean < (best?.bpm ?? .infinity) { best = (mean, start) }
        }
        var end = 0
        var sum = 0.0
        for start in night.indices {
            let windowEnd = night[start].timestamp.addingTimeInterval(settings.windowSeconds)
            guard windowEnd <= to.addingTimeInterval(1) else { break }
            while end < night.count, night[end].timestamp < windowEnd {
                sum += night[end].bpm
                end += 1
            }
            consider(sum: sum, count: end - start, at: night[start].timestamp)
            sum -= night[start].bpm
        }
        // Samples in the last minutes start windows that would run past waking: the window that
        // ends at waking, `(to − windowSeconds)...to`, covers them.
        let lastStart = to.addingTimeInterval(-settings.windowSeconds)
        if lastStart >= from {
            let last = night.filter { $0.timestamp > lastStart }.map(\.bpm)
            consider(sum: last.reduce(0, +), count: last.count, at: lastStart)
        }
        return best
    }
}
