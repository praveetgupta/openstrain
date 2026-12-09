import CoreModels
import Foundation

/// The HRV value of one night and how it was obtained.
public struct NightlyHRVResult: Hashable, Sendable {
    public enum Method: String, Hashable, Sendable {
        /// RMSSD computed here from beat-to-beat intervals recorded during sleep.
        case beatsDuringSleep
        /// Mean of the device's own HRV samples recorded during sleep.
        case samplesDuringSleep
        /// A single sample near waking, because nothing was recorded during sleep.
        case morningSample
    }

    public let valueMs: Double
    public let metric: HRVMetric
    public let method: Method
    /// Windows (beats) or samples the value is built from.
    public let count: Int
    /// True for `.morningSample`: not measured during sleep, so Recovery is low confidence.
    public let isLowConfidence: Bool

    /// Natural log of the value: what baselines and z-scores use.
    public var lnValue: Double { log(valueMs) }
}

/// Nightly HRV (spec §7.2), in order of preference:
///
/// 1. Beat-to-beat intervals during the main sleep: RMSSD per clean `windowSeconds` window over
///    the last `useLastFractionOfSleep` of the night, averaged with extra weight for deep sleep.
///    An interval is clean when it lies in `minRRMs...maxRRMs` and within
///    `maxDeviationFromMedian` of its window's median. Differences are taken only between
///    neighbouring clean beats with no gap in the recording between them. A window whose RMSSD
///    is zero is skipped.
/// 2. Mean of the device's HRV samples during the main sleep (SDNN for Apple Watch).
/// 3. The sample closest to waking, within `morningWindowHours`, flagged low confidence.
public enum NightlyHRV {
    public static func compute(
        sleep: SleepSession,
        beats: [RRInterval],
        samples: [HRVSample],
        config: ScoringConfig
    ) -> NightlyHRVResult? {
        if let fromBeats = fromBeats(beats, sleep: sleep, config: config) {
            return fromBeats
        }
        let during = samples.filter { $0.timestamp >= sleep.start && $0.timestamp <= sleep.end && $0.valueMs > 0 }
        if let metric = dominantMetric(during) {
            let values = during.filter { $0.metric == metric }.map(\.valueMs)
            if let mean = Statistics.mean(values) {
                return NightlyHRVResult(
                    valueMs: mean,
                    metric: metric,
                    method: .samplesDuringSleep,
                    count: values.count,
                    isLowConfidence: false
                )
            }
        }
        let window = config.nightlyHRV.morningWindowHours * 3600
        let nearWake = samples
            .filter { abs($0.timestamp.timeIntervalSince(sleep.end)) <= window && $0.valueMs > 0 }
            .min { abs($0.timestamp.timeIntervalSince(sleep.end)) < abs($1.timestamp.timeIntervalSince(sleep.end)) }
        return nearWake.map {
            NightlyHRVResult(valueMs: $0.valueMs, metric: $0.metric, method: .morningSample, count: 1, isLowConfidence: true)
        }
    }

    /// RMSSD of one window of beats in time order, or nil when too few are clean or the result
    /// is not positive (a perfectly constant rhythm is not a usable HRV reading). A beat's
    /// timestamp marks the end of its interval, so two intervals are neighbours only when the
    /// later timestamp is the later interval's length after the earlier one.
    static func rmssd(ofWindow beats: [RRInterval], config: ScoringConfig) -> Double? {
        let settings = config.nightlyHRV
        let intervals = beats.map(\.ms)
        let inRange = intervals.map { $0 >= settings.minRRMs && $0 <= settings.maxRRMs }
        guard let median = Statistics.median(zip(intervals, inRange).filter(\.1).map(\.0)) else { return nil }
        let clean = zip(intervals, inRange).map { $1 && abs($0 - median) <= settings.maxDeviationFromMedian * median }
        let cleanCount = clean.filter { $0 }.count
        guard cleanCount >= settings.minBeatsPerWindow,
              Double(cleanCount) >= settings.minCleanFraction * Double(intervals.count)
        else { return nil }
        var sumOfSquares = 0.0
        var pairs = 0
        for index in 1..<intervals.count where clean[index] && clean[index - 1] {
            let elapsedMs = beats[index].timestamp.timeIntervalSince(beats[index - 1].timestamp) * 1000
            guard abs(elapsedMs - intervals[index]) <= settings.beatContinuityToleranceMs else { continue }
            let difference = intervals[index] - intervals[index - 1]
            sumOfSquares += difference * difference
            pairs += 1
        }
        guard pairs > 0, sumOfSquares > 0 else { return nil }
        return (sumOfSquares / Double(pairs)).squareRoot()
    }

    private static func fromBeats(_ beats: [RRInterval], sleep: SleepSession, config: ScoringConfig) -> NightlyHRVResult? {
        let settings = config.nightlyHRV
        let length = sleep.end.timeIntervalSince(sleep.start)
        guard length > 0, !beats.isEmpty else { return nil }
        let from = sleep.end.addingTimeInterval(-length * settings.useLastFractionOfSleep)
        let used = beats.filter { $0.timestamp >= from && $0.timestamp <= sleep.end }.sorted { $0.timestamp < $1.timestamp }
        guard !used.isEmpty else { return nil }

        var weightedSum = 0.0
        var totalWeight = 0.0
        var windows = 0
        var windowStart = from
        var index = 0
        while windowStart < sleep.end {
            let windowEnd = windowStart.addingTimeInterval(settings.windowSeconds)
            var window: [RRInterval] = []
            while index < used.count, used[index].timestamp < windowEnd {
                window.append(used[index])
                index += 1
            }
            if let value = rmssd(ofWindow: window, config: config) {
                let weight = 1 + settings.deepSleepExtraWeight * deepFraction(of: sleep, from: windowStart, to: windowEnd)
                weightedSum += value * weight
                totalWeight += weight
                windows += 1
            }
            windowStart = windowEnd
        }
        guard totalWeight > 0 else { return nil }
        return NightlyHRVResult(
            valueMs: weightedSum / totalWeight,
            metric: .rmssd,
            method: .beatsDuringSleep,
            count: windows,
            isLowConfidence: false
        )
    }

    /// Fraction of `from..<to` spent in deep sleep.
    private static func deepFraction(of sleep: SleepSession, from: Date, to: Date) -> Double {
        let length = to.timeIntervalSince(from)
        guard length > 0 else { return 0 }
        let deep = sleep.stages.filter { $0.stage == .deep }.reduce(0.0) { total, stage in
            total + max(0, min(stage.end, to).timeIntervalSince(max(stage.start, from)))
        }
        return min(1, deep / length)
    }

    /// The metric most samples use. Mixed metrics are never averaged together.
    private static func dominantMetric(_ samples: [HRVSample]) -> HRVMetric? {
        let counts = Dictionary(grouping: samples, by: \.metric).mapValues(\.count)
        return counts.max { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }?.key
    }
}
