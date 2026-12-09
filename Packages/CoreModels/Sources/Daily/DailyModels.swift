import Foundation

/// One physiological day: from one wake-up to the next, not midnight to midnight.
public struct Cycle: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// The wake-up that opens the cycle.
    public var start: Date
    /// The next wake-up. Nil while the cycle is still running.
    public var end: Date?
    /// Calendar date of `start` in `timeZoneID`. Exports have one row per wake day.
    public var wakeDay: LocalDay
    public var timeZoneID: String

    public init(id: UUID = UUID(), start: Date, end: Date? = nil, wakeDay: LocalDay, timeZoneID: String) {
        self.id = id
        self.start = start
        self.end = end
        self.wakeDay = wakeDay
        self.timeZoneID = timeZoneID
    }
}

/// Recovery band. The percent limits are scoring constants (`ScoringConfig.recovery`).
public enum RecoveryBand: String, CaseIterable, Codable, Hashable, Sendable {
    case green, yellow, red
}

public enum RecoveryMode: String, CaseIterable, Codable, Hashable, Sendable {
    /// Recovery with HRV (spec §7.8).
    case full
    /// Recovery (Lite): the primary source shares no HRV (spec §7.8b).
    case lite
}

/// Everything computed for one cycle. Every field is optional because any input can be missing.
public struct DailyMetrics: Codable, Hashable, Sendable {
    public var cycleID: UUID
    public var hrvMs: Double?
    public var hrvMetric: HRVMetric?
    public var restingHeartRate: Double?
    public var respiratoryRate: Double?
    public var spo2Percent: Double?
    public var temperatureDeltaCelsius: Double?
    public var sleepNeedSeconds: Double?
    public var sleepActualSeconds: Double?
    /// 0…1.
    public var sleepPerformance: Double?
    /// 0…1.
    public var sleepConsistency: Double?
    public var sleepDebtSeconds: Double?
    /// 0…100.
    public var recovery: Int?
    public var recoveryMode: RecoveryMode?
    /// 0…21.
    public var dayStrain: Double?
    public var cardioLoad: Double?
    public var muscularLoad: Double?
    /// 0…3.
    public var stressAverage: Double?
    public var kilocalories: Double?
    public var steps: Double?
    /// Device profile of the primary recovery source, e.g. "whoop_hk".
    public var sourceProfileID: String?
    public var computedAt: Date
    public var algoVersion: String

    public init(cycleID: UUID, computedAt: Date, algoVersion: String) {
        self.cycleID = cycleID
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }
}

/// One day's scores as another product computed them, from the user's own export of that product.
/// Shown only on trend charts, labelled "(imported)". Never mixed into our own scores.
public struct ImportedDayScore: Codable, Hashable, Sendable {
    public var day: LocalDay
    /// Where it came from, e.g. `.whoopExport`.
    public var source: SourceKind
    /// 0...100.
    public var recovery: Double?
    /// 0...21.
    public var dayStrain: Double?
    /// 0...1.
    public var sleepPerformance: Double?

    public init(day: LocalDay, source: SourceKind, recovery: Double? = nil, dayStrain: Double? = nil, sleepPerformance: Double? = nil) {
        self.day = day
        self.source = source
        self.recovery = recovery
        self.dayStrain = dayStrain
        self.sleepPerformance = sleepPerformance
    }
}

public enum BaselineMetric: String, CaseIterable, Codable, Hashable, Sendable {
    /// Natural log of nightly HRV. One baseline per `HRVMetric`.
    case lnHRV = "ln_hrv"
    case restingHeartRate = "rhr"
    case respiratoryRate = "resp_rate"
    case wristTemperature = "wrist_temp"
    case spo2
    case sleepDuration = "sleep_duration"
    case daytimeHeartRate = "daytime_hr"
    case daytimeLnHRV = "daytime_ln_hrv"
}

/// Rolling personal baseline of one metric (spec §7.1). Baselines are kept per primary source and,
/// for HRV, per metric, so switching devices restarts calibration instead of mixing readings.
public struct Baseline: Codable, Hashable, Sendable {
    public var metric: BaselineMetric
    public var sourceID: UUID?
    public var hrvMetric: HRVMetric?
    public var windowDays: Int
    /// Robust centre (median).
    public var mean: Double
    /// Robust spread (MAD × 1.4826).
    public var sd: Double
    /// Valid nights in the window.
    public var sampleCount: Int
    public var asOf: LocalDay

    public init(
        metric: BaselineMetric,
        sourceID: UUID? = nil,
        hrvMetric: HRVMetric? = nil,
        windowDays: Int,
        mean: Double,
        sd: Double,
        sampleCount: Int,
        asOf: LocalDay
    ) {
        self.metric = metric
        self.sourceID = sourceID
        self.hrvMetric = hrvMetric
        self.windowDays = windowDays
        self.mean = mean
        self.sd = sd
        self.sampleCount = sampleCount
        self.asOf = asOf
    }
}

public enum SexForFormulas: String, CaseIterable, Codable, Hashable, Sendable {
    case male, female, unspecified
}

public enum UnitSystem: String, CaseIterable, Codable, Hashable, Sendable {
    /// kg, km.
    case metric
    /// lb, mi.
    case imperial
}

/// What the user told us about themselves. Used only by on-device formulas.
public struct UserProfile: Codable, Hashable, Sendable {
    public var sexForFormulas: SexForFormulas
    public var birthYear: Int?
    public var heightCm: Double?
    public var weightKg: Double?
    public var maxHeartRateOverride: Double?
    public var restingHeartRateOverride: Double?
    public var sleepBaselineOverrideSeconds: Double?
    public var units: UnitSystem

    public init(
        sexForFormulas: SexForFormulas = .unspecified,
        birthYear: Int? = nil,
        heightCm: Double? = nil,
        weightKg: Double? = nil,
        maxHeartRateOverride: Double? = nil,
        restingHeartRateOverride: Double? = nil,
        sleepBaselineOverrideSeconds: Double? = nil,
        units: UnitSystem = .metric
    ) {
        self.sexForFormulas = sexForFormulas
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.maxHeartRateOverride = maxHeartRateOverride
        self.restingHeartRateOverride = restingHeartRateOverride
        self.sleepBaselineOverrideSeconds = sleepBaselineOverrideSeconds
        self.units = units
    }

    /// Age in whole years on a given day. Nil without a birth year.
    public func age(on day: LocalDay) -> Int? {
        birthYear.map { max(0, day.year - $0) }
    }
}

public enum JournalQuestionKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// Yes or no, stored as 1 or 0.
    case bool
    /// 1–5.
    case scale
    case number
}

public struct JournalQuestion: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var kind: JournalQuestionKind

    public init(id: UUID = UUID(), text: String, kind: JournalQuestionKind) {
        self.id = id
        self.text = text
        self.kind = kind
    }
}

public struct JournalEntry: Codable, Hashable, Sendable {
    public var cycleID: UUID
    public var questionID: UUID
    public var value: Double

    public init(cycleID: UUID, questionID: UUID, value: Double) {
        self.cycleID = cycleID
        self.questionID = questionID
        self.value = value
    }
}
