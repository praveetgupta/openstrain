import CoreModels
import Foundation

/// The highest heart rate in any span of time. Every scored day asks for its last 180 days, so
/// the answer comes from hourly maxima plus the raw samples of the partial hours at either end.
struct HeartRatePeaks: Sendable {
    private static let hourSeconds = 3600.0

    /// Finite samples, oldest first.
    private let samples: [HeartRateSample]
    /// Hour numbers since 1970 that have samples, ascending, and the highest bpm of each.
    private let hours: [Int]
    private let maxima: [Double]

    /// `sorted` must be in time order.
    init(_ sorted: [HeartRateSample]) {
        samples = sorted.filter(\.bpm.isFinite)
        var hours: [Int] = []
        var maxima: [Double] = []
        for sample in samples {
            let hour = Int((sample.timestamp.timeIntervalSince1970 / Self.hourSeconds).rounded(.down))
            if hours.last == hour, let last = maxima.last {
                maxima[maxima.count - 1] = Swift.max(last, sample.bpm)
            } else {
                hours.append(hour)
                maxima.append(sample.bpm)
            }
        }
        self.hours = hours
        self.maxima = maxima
    }

    /// Highest bpm with `from <= timestamp < to`. Nil when there is no sample in that span.
    func max(from: Date, to: Date) -> Double? {
        guard from < to else { return nil }
        let firstWholeHour = Int((from.timeIntervalSince1970 / Self.hourSeconds).rounded(.up))
        let endOfWholeHours = Int((to.timeIntervalSince1970 / Self.hourSeconds).rounded(.down))
        guard firstWholeHour < endOfWholeHours else { return rawMax(from: from, to: to) }
        let whole = maxima[lowerBound(hours, firstWholeHour)..<lowerBound(hours, endOfWholeHours)].max()
        let before = rawMax(from: from, to: Self.start(ofHour: firstWholeHour))
        let after = rawMax(from: Self.start(ofHour: endOfWholeHours), to: to)
        return [whole, before, after].compactMap { $0 }.max()
    }

    private static func start(ofHour hour: Int) -> Date {
        Date(timeIntervalSince1970: Double(hour) * hourSeconds)
    }

    private func rawMax(from: Date, to: Date) -> Double? {
        let times = samples.lazy.map(\.timestamp)
        let start = lowerBound(times, from)
        return samples[start..<Swift.max(start, lowerBound(times, to))].map(\.bpm).max()
    }

    /// First index whose element is not less than `value`, in an ascending collection.
    private func lowerBound<C: RandomAccessCollection, T: Comparable>(_ sorted: C, _ value: T) -> Int
    where C.Element == T, C.Index == Int {
        var low = sorted.startIndex
        var high = sorted.endIndex
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
