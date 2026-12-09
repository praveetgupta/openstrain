import Foundation

public enum SleepStage: String, CaseIterable, Codable, Hashable, Sendable {
    /// In bed, no stage information.
    case inBed
    case awake
    /// Light sleep (Apple Health calls it Core).
    case light
    case deep
    case rem
    /// Asleep, stage unknown.
    case asleepUnspecified

    public var isAsleep: Bool {
        switch self {
        case .light, .deep, .rem, .asleepUnspecified: true
        case .inBed, .awake: false
        }
    }
}

public struct SleepStageInterval: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var stage: SleepStage

    public init(start: Date, end: Date, stage: SleepStage) {
        self.start = start
        self.end = end
        self.stage = stage
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One sleep or nap. `stages` come from one source, sorted by start; asleep and awake intervals
/// do not overlap each other (the adapter normalises them), while `inBed` may span the others.
public struct SleepSession: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    /// IANA time zone the wearer was in, e.g. "Asia/Kolkata".
    public var timeZoneID: String
    public var isNap: Bool
    public var stages: [SleepStageInterval]

    public init(id: UUID = UUID(), start: Date, end: Date, timeZoneID: String, isNap: Bool = false, stages: [SleepStageInterval]) {
        self.id = id
        self.start = start
        self.end = end
        self.timeZoneID = timeZoneID
        self.isNap = isNap
        self.stages = stages
    }

    /// Seconds in a stage.
    public func seconds(in stage: SleepStage) -> TimeInterval {
        stages.lazy.filter { $0.stage == stage }.reduce(0) { $0 + $1.duration }
    }

    public var asleepSeconds: TimeInterval {
        stages.lazy.filter(\.stage.isAsleep).reduce(0) { $0 + $1.duration }
    }

    public var awakeSeconds: TimeInterval { seconds(in: .awake) }
    public var lightSeconds: TimeInterval { seconds(in: .light) }
    public var deepSeconds: TimeInterval { seconds(in: .deep) }
    public var remSeconds: TimeInterval { seconds(in: .rem) }

    /// Time covered by any interval (in bed, awake or asleep), counting overlaps once.
    /// Falls back to `end − start` when there are no intervals.
    public var inBedSeconds: TimeInterval {
        guard !stages.isEmpty else { return max(0, end.timeIntervalSince(start)) }
        var total: TimeInterval = 0
        var coveredUntil: Date?
        for interval in stages.sorted(by: { $0.start < $1.start }) {
            let from = max(interval.start, coveredUntil ?? interval.start)
            if interval.end > from {
                total += interval.end.timeIntervalSince(from)
                coveredUntil = interval.end
            }
        }
        return total
    }

    /// Seconds from the start of the session to the first asleep interval. Nil when never asleep.
    public var latencySeconds: TimeInterval? {
        guard let firstAsleep = stages.lazy.filter(\.stage.isAsleep).map(\.start).min() else { return nil }
        return max(0, firstAsleep.timeIntervalSince(start))
    }

    /// Asleep ÷ in bed, 0…1. Nil when there is no time in bed.
    public var efficiency: Double? {
        let inBed = inBedSeconds
        guard inBed > 0 else { return nil }
        return min(1, asleepSeconds / inBed)
    }
}
