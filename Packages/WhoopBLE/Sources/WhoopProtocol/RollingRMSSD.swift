import Foundation

public struct TimedRR: Equatable, Sendable {
    public let end: Date
    public let milliseconds: Double

    public static func intervals(_ milliseconds: [Double], endingAt lastBeat: Date) -> [Self] {
        var time = lastBeat
        var beats: [Self] = []
        for value in milliseconds.reversed() {
            if (250...2_500).contains(value) {
                beats.append(Self(end: time, milliseconds: value))
            }
            if value.isFinite, value >= 0 {
                time = time.addingTimeInterval(-min(value, 10_000) / 1_000)
            }
        }
        return beats.reversed()
    }
}

public struct RollingRMSSD: Sendable {
    private var beats: [TimedRR] = []
    public var count: Int { beats.count }

    public init() {}

    public mutating func append(_ intervals: [TimedRR], now: Date) {
        let lastEnd = beats.last?.end ?? .distantPast
        beats += intervals.filter { $0.end > lastEnd }
        beats.removeAll { now.timeIntervalSince($0.end) > 60 }
    }

    public var milliseconds: Double? {
        guard beats.count >= 3 else { return nil }
        var squared = 0.0
        var pairs = 0
        for (previous, next) in zip(beats, beats.dropFirst()) {
            let gap = next.end.timeIntervalSince(previous.end) * 1_000
            let change = next.milliseconds - previous.milliseconds
            if abs(gap - next.milliseconds) <= 300, abs(change) <= 250 {
                squared += change * change
                pairs += 1
            }
        }
        return pairs >= 2 ? (squared / Double(pairs)).squareRoot() : nil
    }
}
