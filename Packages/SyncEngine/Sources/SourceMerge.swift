import CoreModels
import Foundation
import Storage

/// Resolves overlapping data from several sources by source priority (lower number wins).
///
/// Nothing is thrown away in the database: every source's samples stay stored under their
/// source. These functions pick what scoring uses, so reordering sources needs no new sync.
public enum SourceMerge {
    /// One series from several: in each `bucketSeconds` slot only the samples of the
    /// best-priority source that has any sample there are kept. A watch and a band that both
    /// record a run therefore do not count the same minutes twice, and a source that only covers
    /// part of the day is filled in by the others elsewhere. Sources missing from `priority` rank last.
    public static func timeSeries<Sample: Hashable & Sendable>(
        _ samples: [Sourced<Sample>],
        priority: [UUID: Int],
        bucketSeconds: TimeInterval = 60,
        time: (Sample) -> Date
    ) -> [Sample] {
        guard bucketSeconds > 0 else { return samples.map(\.value) }
        func rank(_ source: UUID) -> Int { priority[source] ?? Int.max }
        var winner: [Int: UUID] = [:]
        for sample in samples {
            let bucket = Int((time(sample.value).timeIntervalSince1970 / bucketSeconds).rounded(.down))
            if let current = winner[bucket] {
                if (rank(sample.sourceID), sample.sourceID.uuidString) < (rank(current), current.uuidString) {
                    winner[bucket] = sample.sourceID
                }
            } else {
                winner[bucket] = sample.sourceID
            }
        }
        return samples
            .filter { winner[Int((time($0.value).timeIntervalSince1970 / bucketSeconds).rounded(.down))] == $0.sourceID }
            .map(\.value)
            .sorted { time($0) < time($1) }
    }

    /// The total of one period from the best-priority source that has anything in it. Steps and
    /// energy from a phone and a watch are never added together.
    public static func total<Sample: Hashable & Sendable>(
        _ samples: some Sequence<Sourced<Sample>>,
        priority: [UUID: Int],
        value: (Sample) -> Double
    ) -> Double? {
        var totals: [UUID: Double] = [:]
        for sample in samples {
            totals[sample.sourceID, default: 0] += value(sample.value)
        }
        let best = totals.keys.min { (priority[$0] ?? Int.max, $0.uuidString) < (priority[$1] ?? Int.max, $1.uuidString) }
        return best.flatMap { totals[$0] }
    }
}
