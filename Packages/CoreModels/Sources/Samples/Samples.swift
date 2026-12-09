import Foundation

// Point and interval samples. SI units, UTC instants. None of them carries its source: a sample
// travels inside a `NormalizedRecord` (which has the origin) and is stored with a source id.

public struct HeartRateSample: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var bpm: Double
    public var context: SampleContext

    public init(timestamp: Date, bpm: Double, context: SampleContext = .unknown) {
        self.timestamp = timestamp
        self.bpm = bpm
        self.context = context
    }
}

public struct HRVSample: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var valueMs: Double
    public var metric: HRVMetric
    public var context: SampleContext

    public init(timestamp: Date, valueMs: Double, metric: HRVMetric, context: SampleContext = .unknown) {
        self.timestamp = timestamp
        self.valueMs = valueMs
        self.metric = metric
        self.context = context
    }
}

/// One beat-to-beat interval. `timestamp` is the beat that ends the interval.
public struct RRInterval: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var ms: Double

    public init(timestamp: Date, ms: Double) {
        self.timestamp = timestamp
        self.ms = ms
    }
}

public enum RestingHeartRateMethod: String, CaseIterable, Codable, Hashable, Sendable {
    /// The value the device or Apple Health reported.
    case device
    /// Our own: lowest 5-minute rolling mean of heart rate during the main sleep (spec §7.3).
    case overnightLowest
    case manual
}

public struct RestingHeartRate: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var timestamp: Date
    public var bpm: Double
    public var method: RestingHeartRateMethod

    public init(day: LocalDay, timestamp: Date, bpm: Double, method: RestingHeartRateMethod) {
        self.day = day
        self.timestamp = timestamp
        self.bpm = bpm
        self.method = method
    }
}

public struct RespiratoryRateSample: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var breathsPerMinute: Double
    public var context: SampleContext

    public init(timestamp: Date, breathsPerMinute: Double, context: SampleContext = .unknown) {
        self.timestamp = timestamp
        self.breathsPerMinute = breathsPerMinute
        self.context = context
    }
}

public struct SpO2Sample: Codable, Hashable, Sendable {
    public var timestamp: Date
    /// 0–100.
    public var percent: Double

    public init(timestamp: Date, percent: Double) {
        self.timestamp = timestamp
        self.percent = percent
    }
}

public struct WristTemperatureSample: Codable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Hashable, Sendable {
        /// Skin temperature in °C. Our baseline turns it into a delta.
        case absolute
        /// Already a difference from the device's own baseline, in °C.
        case deltaFromBaseline
    }

    public var day: LocalDay
    public var timestamp: Date
    public var celsius: Double
    public var kind: Kind

    public init(day: LocalDay, timestamp: Date, celsius: Double, kind: Kind) {
        self.day = day
        self.timestamp = timestamp
        self.celsius = celsius
        self.kind = kind
    }
}

public struct VO2MaxSample: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var mlPerKgMin: Double

    public init(timestamp: Date, mlPerKgMin: Double) {
        self.timestamp = timestamp
        self.mlPerKgMin = mlPerKgMin
    }
}

public struct StepCountSample: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var count: Double

    public init(start: Date, end: Date, count: Double) {
        self.start = start
        self.end = end
        self.count = count
    }
}

public struct ActiveEnergySample: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var kilocalories: Double

    public init(start: Date, end: Date, kilocalories: Double) {
        self.start = start
        self.end = end
        self.kilocalories = kilocalories
    }
}

public struct BodyMassSample: Codable, Hashable, Sendable {
    public var timestamp: Date
    public var kilograms: Double

    public init(timestamp: Date, kilograms: Double) {
        self.timestamp = timestamp
        self.kilograms = kilograms
    }
}

public struct MenstrualFlowSample: Codable, Hashable, Sendable {
    public enum Level: String, CaseIterable, Codable, Hashable, Sendable {
        case none, unspecified, light, medium, heavy
    }

    public var day: LocalDay
    public var level: Level

    public init(day: LocalDay, level: Level) {
        self.day = day
        self.level = level
    }
}
