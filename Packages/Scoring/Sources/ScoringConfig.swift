import CoreModels
import Foundation

/// Every tunable scoring constant, loaded from `Resources/ScoringConfig.json`.
///
/// Scoring functions take a `ScoringConfig` as an argument and never read globals, so the same
/// JSON fixtures can drive a future Kotlin port. Each property lists its allowed range and
/// `validate()` enforces it, so an out-of-range edit fails the tests instead of shipping. Bump
/// `algoVersion` whenever a change alters a stored score, and log it in `docs/ALGO_CHANGELOG.md`.
public struct ScoringConfig: Codable, Equatable, Sendable {
    /// Rolling personal baselines (spec §7.1).
    public struct Baseline: Codable, Equatable, Sendable {
        /// Valid nights in the window. 7...90.
        public var windowNights: Int
        /// Nights older than this many days before the scored day are ignored. `windowNights`...365.
        public var maxLookbackDays: Int
        /// Fewer valid nights than this: no baseline, no score. 2...`calibrationNights`.
        public var minNights: Int
        /// Fewer valid nights than this: scores are shown as "calibrating". `minNights`...60.
        public var calibrationNights: Int
        /// Scales the median absolute deviation to a standard deviation. 1...2 (1.4826 for normal data).
        public var madToSD: Double
        /// Values and z-scores are clamped to this many SDs from the centre. 1...6.
        public var winsorSD: Double
        /// Smallest SD per metric (keyed by `BaselineMetric` raw value), so near-constant data
        /// cannot produce huge z-scores. Every metric needs an entry greater than 0.
        public var sdFloor: [String: Double]
    }

    /// Nightly HRV from beat-to-beat intervals or from the device's samples (spec §7.2).
    public struct NightlyHRV: Codable, Equatable, Sendable {
        /// RR intervals outside this range are artefacts. 200...600 ms and 1200...3000 ms.
        public var minRRMs: Double
        public var maxRRMs: Double
        /// An interval further than this fraction from its window's median is rejected. 0.05...0.5.
        public var maxDeviationFromMedian: Double
        /// Length of one RMSSD window. 60...600 s.
        public var windowSeconds: Double
        /// A window with fewer clean beats is skipped. 20...500.
        public var minBeatsPerWindow: Int
        /// A window where less than this fraction of beats is clean is skipped. 0.5...1.
        public var minCleanFraction: Double
        /// Two intervals are neighbouring beats only when the later one ends its own length after
        /// the earlier one, give or take this many ms. Otherwise the recording has a gap between
        /// them and their difference is not used. 1...200 ms.
        public var beatContinuityToleranceMs: Double
        /// Only this last fraction of the sleep is used. 0.3...1.
        public var useLastFractionOfSleep: Double
        /// Extra weight of a window that lies entirely in deep sleep (weight = 1 + this × deep fraction). 0...5.
        public var deepSleepExtraWeight: Double
        /// Without overnight data, a sample within this many hours of waking is used, at low confidence. 0.5...6.
        public var morningWindowHours: Double
    }

    /// Resting heart rate: lowest rolling mean of overnight heart rate (spec §7.3).
    public struct RestingHR: Codable, Equatable, Sendable {
        /// Length of the rolling window. 60...900 s.
        public var windowSeconds: Double
        /// A window with fewer samples is skipped. 1...30.
        public var minSamplesPerWindow: Int
        /// Samples outside this range are ignored. 20...40 and 90...150 bpm.
        public var minBPM: Double
        public var maxBPM: Double
    }

    /// Sleep need, performance and consistency (spec §7.4).
    public struct Sleep: Codable, Equatable, Sendable {
        /// Sleep need before adjustments when nothing is learned or set. 6...10 h in seconds.
        public var defaultNeedSeconds: Double
        /// Bounds of the total sleep need after adjustments. 4...8 h and 8...12 h in seconds.
        public var minNeedSeconds: Double
        public var maxNeedSeconds: Double
        /// Day strain above this adds sleep need. 0...21.
        public var strainThreshold: Double
        /// Minutes added per strain point above the threshold. 0...15.
        public var strainMinutesPerPoint: Double
        /// Most the strain adjustment can add. 0...120 min.
        public var strainCapMinutes: Double
        /// Share of the recent shortfall added to tonight's need. 0...1.
        public var debtFraction: Double
        /// Previous nights whose shortfall counts as debt. 1...7.
        public var debtNights: Int
        /// Most the debt adjustment can add. 0...180 min.
        public var debtCapMinutes: Double
        /// Naps reduce need by their length, up to this share of the strain and debt adjustments. 0...1.
        public var napCreditMaxFraction: Double
        /// Nights needed before the personal baseline need is learned. 7...60.
        public var learnAfterNights: Int
        /// A night counts for learning only after a day with strain at or below this. 0...21.
        public var learnMaxStrain: Double
        /// ...and with sleep debt at or below this. 0...240 min.
        public var learnMaxDebtMinutes: Double
        /// Previous nights tonight's timing is compared with. 1...14.
        public var consistencyNights: Int
        /// Time to fall asleep assumed when none is known. 0...3600 s.
        public var defaultLatencySeconds: Double
        /// Sleep performance that counts as neutral for Recovery, and its spread. 0.5...1 and 0.02...0.5.
        public var performanceCenter: Double
        public var performanceSD: Double
    }

    /// Heart-rate zones by heart-rate reserve (spec §7.5).
    public struct Zones: Codable, Equatable, Sendable {
        /// Tanaka: HRmax = intercept − slope × age. 190...220 and 0.4...1.
        public var tanakaIntercept: Double
        public var tanakaSlope: Double
        /// Days of history searched for the highest observed heart rate. 30...730.
        public var observedMaxDays: Int
        /// The observed maximum is used only if it reaches this share of the Tanaka value. 0.7...1.
        public var observedMinFractionOfTanaka: Double
        /// Used when there is no age and no observed maximum. 150...210 bpm.
        public var defaultMaxHR: Double
        /// Used when there is no resting baseline yet. 40...80 bpm.
        public var defaultRestHR: Double
        /// Lower bound of zones 1...5 as a fraction of heart-rate reserve. Five increasing values in 0...1.
        public var lowerBounds: [Double]
    }

    /// Banister TRIMP (spec §7.6): per minute, `HRr × a × e^(b × HRr)`.
    public struct Cardio: Codable, Equatable, Sendable {
        public struct Coefficients: Codable, Equatable, Sendable {
            /// 0.3...1.5.
            public var a: Double
            /// 1...3.
            public var b: Double
        }

        public var male: Coefficients
        public var female: Coefficients
        /// Minutes at or below this heart-rate reserve do not count (sedentary noise). 0...0.4.
        public var minReserve: Double
        /// A sample stands for the time until the next one, at most this long. 30...900 s.
        public var maxSampleGapSeconds: Double
        /// How long the last sample of a period stands for. 1...300 s.
        public var lastSampleSeconds: Double
    }

    /// The 0–21 strain scale (spec §7.6): `scaleMax × ln(1 + load / k) / ln(1 + maxLoad / k)`.
    public struct Strain: Codable, Equatable, Sendable {
        /// Top of the scale. 10...30 (21 keeps the familiar range).
        public var scaleMax: Double
        /// Curvature: smaller values make easy days score higher. 5...200. 10 meets the spec's
        /// calibration targets (45 min in zone 2 scores 10–12); the spec's starting value of 30 does not.
        public var k: Double
        /// Load that maps to `scaleMax`. 200...2000.
        public var maxLoad: Double
    }

    /// Recovery 0–100 (spec §7.8 and §7.8b).
    public struct Recovery: Codable, Equatable, Sendable {
        public struct Weights: Codable, Equatable, Sendable {
            /// Each 0...1; the five add up to 1.
            public var hrv: Double
            public var rhr: Double
            public var sleep: Double
            public var resp: Double
            public var temp: Double

            var total: Double { hrv + rhr + sleep + resp + temp }
        }

        /// Weights when the primary source shares dense HRV.
        public var fullWeights: Weights
        /// Weights of Recovery (Lite). `hrv` must be 0.
        public var liteWeights: Weights
        /// Recovery (Lite) with sparse HRV: HRV gets this weight and the lite weights shrink to make room. 0...0.6.
        public var sparseHRVWeight: Double
        /// Blood oxygen this many SDs below baseline triggers the penalty. 1...4.
        public var spo2PenaltyBelowSD: Double
        /// Subtracted from the combined z-score when blood oxygen is low. 0...0.5.
        public var spo2Penalty: Double
        /// `recovery = round(100 × Φ(z × zScale + zOffset))`. 0.5...2 and −1...1 (0.25 puts a typical night near 60).
        public var zScale: Double
        public var zOffset: Double
        /// Band limits in percent: green from `greenFrom`, yellow from `yellowFrom`, red below. 1...99, yellow < green.
        public var greenFrom: Int
        public var yellowFrom: Int
    }

    /// Recommended strain for the day (spec §7.8) and the acute:chronic workload ratio (§7.10).
    public struct StrainTarget: Codable, Equatable, Sendable {
        /// Recommended strain range per recovery band: two increasing values in 0...21 each.
        public var green: [Double]
        public var yellow: [Double]
        public var red: [Double]
        /// ACWR = sum of the last `acwrAcuteDays` ÷ (sum of the last `acwrChronicDays` × acute ÷ chronic). 3...14 and 14...84.
        public var acwrAcuteDays: Int
        public var acwrChronicDays: Int
        /// Days of strain needed before the ratio is used. `acwrAcuteDays`...`acwrChronicDays`.
        public var acwrMinDays: Int
        /// Above this ratio the load has spiked: the target moves by `acwrSpikeShift` (negative). 1.1...3 and −6...0.
        public var acwrSpikeAbove: Double
        public var acwrSpikeShift: Double
        /// Below this ratio training has dropped off: the target moves by `acwrLowShift`. 0.2...1 and 0...4.
        public var acwrLowBelow: Double
        public var acwrLowShift: Double
    }

    /// Stored next to every computed score. "major.minor.patch".
    public var algoVersion: String
    public var baseline: Baseline
    public var nightlyHRV: NightlyHRV
    public var restingHR: RestingHR
    public var sleep: Sleep
    public var zones: Zones
    public var cardio: Cardio
    public var strain: Strain
    public var recovery: Recovery
    public var strainTarget: StrainTarget
    /// Strength constants (lane B). `StrengthConfig.validate()` checks them.
    public var strength: StrengthConfig

    public enum ConfigError: Error, Equatable {
        case bundledConfigMissing
        /// `field` is outside its documented range.
        case outOfRange(field: String)
    }

    /// Decodes and validates a config from JSON data.
    public static func decode(_ data: Data) throws -> ScoringConfig {
        let config = try JSONDecoder().decode(ScoringConfig.self, from: data)
        try config.validate()
        return config
    }

    /// The config shipped inside the app.
    public static func bundled() throws -> ScoringConfig {
        guard let url = Bundle.module.url(forResource: "ScoringConfig", withExtension: "json") else {
            throw ConfigError.bundledConfigMissing
        }
        return try decode(Data(contentsOf: url))
    }

    /// Throws `ConfigError.outOfRange` for the first value outside its documented range.
    public func validate() throws {
        func check(_ isValid: Bool, _ field: String) throws {
            if !isValid { throw ConfigError.outOfRange(field: field) }
        }
        let versionParts = algoVersion.split(separator: ".", omittingEmptySubsequences: false)
        try check(versionParts.count == 3 && versionParts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }, "algoVersion")

        try check((7...90).contains(baseline.windowNights), "baseline.windowNights")
        try check((baseline.windowNights...365).contains(baseline.maxLookbackDays), "baseline.maxLookbackDays")
        try check(baseline.minNights >= 2 && baseline.minNights <= baseline.calibrationNights, "baseline.minNights")
        try check(baseline.calibrationNights <= 60, "baseline.calibrationNights")
        try check((1...2).contains(baseline.madToSD), "baseline.madToSD")
        try check((1...6).contains(baseline.winsorSD), "baseline.winsorSD")
        for metric in BaselineMetric.allCases {
            try check((baseline.sdFloor[metric.rawValue] ?? 0) > 0, "baseline.sdFloor.\(metric.rawValue)")
        }

        try check((200...600).contains(nightlyHRV.minRRMs), "nightlyHRV.minRRMs")
        try check((1200...3000).contains(nightlyHRV.maxRRMs), "nightlyHRV.maxRRMs")
        try check((0.05...0.5).contains(nightlyHRV.maxDeviationFromMedian), "nightlyHRV.maxDeviationFromMedian")
        try check((60...600).contains(nightlyHRV.windowSeconds), "nightlyHRV.windowSeconds")
        try check((20...500).contains(nightlyHRV.minBeatsPerWindow), "nightlyHRV.minBeatsPerWindow")
        try check((0.5...1).contains(nightlyHRV.minCleanFraction), "nightlyHRV.minCleanFraction")
        try check((1...200).contains(nightlyHRV.beatContinuityToleranceMs), "nightlyHRV.beatContinuityToleranceMs")
        try check((0.3...1).contains(nightlyHRV.useLastFractionOfSleep), "nightlyHRV.useLastFractionOfSleep")
        try check((0...5).contains(nightlyHRV.deepSleepExtraWeight), "nightlyHRV.deepSleepExtraWeight")
        try check((0.5...6).contains(nightlyHRV.morningWindowHours), "nightlyHRV.morningWindowHours")

        try check((60...900).contains(restingHR.windowSeconds), "restingHR.windowSeconds")
        try check((1...30).contains(restingHR.minSamplesPerWindow), "restingHR.minSamplesPerWindow")
        try check((20...40).contains(restingHR.minBPM), "restingHR.minBPM")
        try check((90...150).contains(restingHR.maxBPM), "restingHR.maxBPM")

        try check((21_600...36_000).contains(sleep.defaultNeedSeconds), "sleep.defaultNeedSeconds")
        try check((14_400...28_800).contains(sleep.minNeedSeconds), "sleep.minNeedSeconds")
        try check((28_800...43_200).contains(sleep.maxNeedSeconds), "sleep.maxNeedSeconds")
        try check((0...21).contains(sleep.strainThreshold), "sleep.strainThreshold")
        try check((0...15).contains(sleep.strainMinutesPerPoint), "sleep.strainMinutesPerPoint")
        try check((0...120).contains(sleep.strainCapMinutes), "sleep.strainCapMinutes")
        try check((0...1).contains(sleep.debtFraction), "sleep.debtFraction")
        try check((1...7).contains(sleep.debtNights), "sleep.debtNights")
        try check((0...180).contains(sleep.debtCapMinutes), "sleep.debtCapMinutes")
        try check((0...1).contains(sleep.napCreditMaxFraction), "sleep.napCreditMaxFraction")
        try check((7...60).contains(sleep.learnAfterNights), "sleep.learnAfterNights")
        try check((0...21).contains(sleep.learnMaxStrain), "sleep.learnMaxStrain")
        try check((0...240).contains(sleep.learnMaxDebtMinutes), "sleep.learnMaxDebtMinutes")
        try check((1...14).contains(sleep.consistencyNights), "sleep.consistencyNights")
        try check((0...3600).contains(sleep.defaultLatencySeconds), "sleep.defaultLatencySeconds")
        try check((0.5...1).contains(sleep.performanceCenter), "sleep.performanceCenter")
        try check((0.02...0.5).contains(sleep.performanceSD), "sleep.performanceSD")

        try check((190...220).contains(zones.tanakaIntercept), "zones.tanakaIntercept")
        try check((0.4...1).contains(zones.tanakaSlope), "zones.tanakaSlope")
        try check((30...730).contains(zones.observedMaxDays), "zones.observedMaxDays")
        try check((0.7...1).contains(zones.observedMinFractionOfTanaka), "zones.observedMinFractionOfTanaka")
        try check((150...210).contains(zones.defaultMaxHR), "zones.defaultMaxHR")
        try check((40...80).contains(zones.defaultRestHR), "zones.defaultRestHR")
        let bounds = zones.lowerBounds
        let increasing = zip(bounds, bounds.dropFirst()).allSatisfy { $0 < $1 }
        try check(bounds.count == 5 && increasing && bounds.allSatisfy { $0 > 0 && $0 < 1 }, "zones.lowerBounds")

        for (name, value) in [("male", cardio.male), ("female", cardio.female)] {
            try check((0.3...1.5).contains(value.a), "cardio.\(name).a")
            try check((1...3).contains(value.b), "cardio.\(name).b")
        }
        try check((0...0.4).contains(cardio.minReserve), "cardio.minReserve")
        try check((30...900).contains(cardio.maxSampleGapSeconds), "cardio.maxSampleGapSeconds")
        try check((1...300).contains(cardio.lastSampleSeconds), "cardio.lastSampleSeconds")

        try check((10...30).contains(strain.scaleMax), "strain.scaleMax")
        try check((5...200).contains(strain.k), "strain.k")
        try check((200...2000).contains(strain.maxLoad), "strain.maxLoad")

        for (name, weights) in [("fullWeights", recovery.fullWeights), ("liteWeights", recovery.liteWeights)] {
            let parts = [weights.hrv, weights.rhr, weights.sleep, weights.resp, weights.temp]
            try check(parts.allSatisfy { (0...1).contains($0) } && abs(weights.total - 1) < 1e-9, "recovery.\(name)")
        }
        try check(recovery.liteWeights.hrv == 0, "recovery.liteWeights.hrv")
        try check((0...0.6).contains(recovery.sparseHRVWeight), "recovery.sparseHRVWeight")
        try check((1...4).contains(recovery.spo2PenaltyBelowSD), "recovery.spo2PenaltyBelowSD")
        try check((0...0.5).contains(recovery.spo2Penalty), "recovery.spo2Penalty")
        try check((0.5...2).contains(recovery.zScale), "recovery.zScale")
        try check((-1...1).contains(recovery.zOffset), "recovery.zOffset")
        try check((1...99).contains(recovery.greenFrom) && (1...99).contains(recovery.yellowFrom), "recovery.greenFrom")
        try check(recovery.yellowFrom < recovery.greenFrom, "recovery.yellowFrom")

        for (name, band) in [("green", strainTarget.green), ("yellow", strainTarget.yellow), ("red", strainTarget.red)] {
            let valid = band.count == 2 && band[0] < band[1] && band.allSatisfy { (0...strain.scaleMax).contains($0) }
            try check(valid, "strainTarget.\(name)")
        }
        try check((3...14).contains(strainTarget.acwrAcuteDays), "strainTarget.acwrAcuteDays")
        try check((14...84).contains(strainTarget.acwrChronicDays), "strainTarget.acwrChronicDays")
        try check((strainTarget.acwrAcuteDays...strainTarget.acwrChronicDays).contains(strainTarget.acwrMinDays), "strainTarget.acwrMinDays")
        try check((1.1...3).contains(strainTarget.acwrSpikeAbove), "strainTarget.acwrSpikeAbove")
        try check((-6...0).contains(strainTarget.acwrSpikeShift), "strainTarget.acwrSpikeShift")
        try check((0.2...1).contains(strainTarget.acwrLowBelow), "strainTarget.acwrLowBelow")
        try check((0...4).contains(strainTarget.acwrLowShift), "strainTarget.acwrLowShift")

        try strength.validate()
    }
}
