import CoreModels
import Foundation

/// One input of a score and what it did to the result: the rows of "How this is calculated".
public struct Contribution: Hashable, Sendable {
    /// Stable key: "hrv", "rhr", "sleep", "resp", "temp", "spo2".
    public let name: String
    /// Today's value in display units (ms, bpm, fraction, breaths/min, °C, %). Nil when not applicable.
    public let rawValue: Double?
    /// The personal baseline in the same units. Nil when the input has none.
    public let baseline: Double?
    /// Distance from the baseline in SDs.
    public let zScore: Double
    /// Weight after renormalising for missing inputs.
    public let weight: Double
    /// Recovery points this input added (positive) or took away (negative).
    public let pointsDelta: Double
}

/// A night's value of one metric with the baseline it is compared with.
public struct MetricReading: Hashable, Sendable {
    public let value: Double
    public let baseline: BaselineEstimate

    public init(value: Double, baseline: BaselineEstimate) {
        self.value = value
        self.baseline = baseline
    }
}

public struct RecoveryInputs: Hashable, Sendable {
    /// ln(HRV in ms) against the ln baseline of the same metric and source.
    public var lnHRV: MetricReading?
    /// True when the HRV value is not from sleep (a morning sample): lowers confidence.
    public var hrvIsLowConfidence: Bool
    public var restingHR: MetricReading?
    /// 0...1.
    public var sleepPerformance: Double?
    public var respiratoryRate: MetricReading?
    public var temperature: MetricReading?
    public var spo2: MetricReading?

    public init(
        lnHRV: MetricReading? = nil,
        hrvIsLowConfidence: Bool = false,
        restingHR: MetricReading? = nil,
        sleepPerformance: Double? = nil,
        respiratoryRate: MetricReading? = nil,
        temperature: MetricReading? = nil,
        spo2: MetricReading? = nil
    ) {
        self.lnHRV = lnHRV
        self.hrvIsLowConfidence = hrvIsLowConfidence
        self.restingHR = restingHR
        self.sleepPerformance = sleepPerformance
        self.respiratoryRate = respiratoryRate
        self.temperature = temperature
        self.spo2 = spo2
    }
}

public enum ScoreConfidence: String, Hashable, Sendable {
    case high, medium, low
}

public struct RecoveryResult: Hashable, Sendable {
    /// 0...100.
    public let score: Int
    public let band: RecoveryBand
    public let mode: RecoveryMode
    /// The combined z-score before the mapping to percent.
    public let combinedZ: Double
    public let contributions: [Contribution]
    public let confidence: ScoreConfidence
    /// True while any baseline used has fewer nights than `calibrationNights`.
    public let isCalibrating: Bool
}

/// Recovery (spec §7.8) and Recovery Lite (§7.8b).
///
///     full:  z = 0.55·z(lnHRV) − 0.20·z(RHR) + 0.15·zSleep − 0.05·|z(resp)| − 0.05·|z(temp)|
///     lite:  z =               − 0.45·z(RHR) + 0.35·zSleep − 0.10·|z(resp)| − 0.10·|z(temp)|
///     lite with sparse HRV: HRV gets `sparseHRVWeight`, the lite weights are scaled by (1 − it)
///     blood oxygen more than `spo2PenaltyBelowSD` SDs below baseline: z −= `spo2Penalty`
///     recovery = round(100 × Φ(z × zScale + zOffset))
///
/// A missing input drops out and the remaining weights are scaled up so they still add up to 1.
/// These are wellness estimates from the user's own baseline, not medical measurements.
public enum Recovery {
    /// Returns nil when neither HRV nor resting heart rate is available.
    public static func score(_ inputs: RecoveryInputs, mode: RecoveryMode, usesSparseHRV: Bool, config: ScoringConfig) -> RecoveryResult? {
        let settings = config.recovery
        var weights = mode == .full ? settings.fullWeights : settings.liteWeights
        if mode == .lite, usesSparseHRV {
            let rest = 1 - settings.sparseHRVWeight
            weights = ScoringConfig.Recovery.Weights(
                hrv: settings.sparseHRVWeight,
                rhr: weights.rhr * rest,
                sleep: weights.sleep * rest,
                resp: weights.resp * rest,
                temp: weights.temp * rest
            )
        }

        var terms: [Term] = []
        if let reading = inputs.lnHRV, weights.hrv > 0 {
            let zScore = Baselines.zScore(of: reading.value, against: reading.baseline, config: config)
            terms.append(Term(name: "hrv", weight: weights.hrv, term: zScore, zScore: zScore, raw: exp(reading.value), baseline: exp(reading.baseline.center)))
        }
        if let reading = inputs.restingHR {
            let zScore = Baselines.zScore(of: reading.value, against: reading.baseline, config: config)
            terms.append(Term(name: "rhr", weight: weights.rhr, term: -zScore, zScore: zScore, raw: reading.value, baseline: reading.baseline.center))
        }
        guard !terms.isEmpty else { return nil }
        if let performance = inputs.sleepPerformance {
            let zScore = SleepScoring.performanceZ(performance, config: config)
            terms.append(Term(name: "sleep", weight: weights.sleep, term: zScore, zScore: zScore, raw: performance, baseline: config.sleep.performanceCenter))
        }
        if let reading = inputs.respiratoryRate {
            let zScore = Baselines.zScore(of: reading.value, against: reading.baseline, config: config)
            terms.append(Term(name: "resp", weight: weights.resp, term: -abs(zScore), zScore: zScore, raw: reading.value, baseline: reading.baseline.center))
        }
        if let reading = inputs.temperature {
            let zScore = Baselines.zScore(of: reading.value, against: reading.baseline, config: config)
            terms.append(Term(name: "temp", weight: weights.temp, term: -abs(zScore), zScore: zScore, raw: reading.value, baseline: reading.baseline.center))
        }

        let present = terms.reduce(0) { $0 + $1.weight }
        let scale = present > 0 ? weights.total / present : 0
        // After renormalising, `term` holds the part of the combined z-score the input accounts for.
        var parts = terms.map {
            Term(name: $0.name, weight: $0.weight * scale, term: $0.weight * scale * $0.term, zScore: $0.zScore, raw: $0.raw, baseline: $0.baseline)
        }
        if let reading = inputs.spo2 {
            let zScore = Baselines.zScore(of: reading.value, against: reading.baseline, config: config)
            // The threshold is compared with the unclamped distance: it may lie beyond `winsorSD`.
            let distance = reading.baseline.sd > 0 ? (reading.value - reading.baseline.center) / reading.baseline.sd : 0
            let penalty = distance < -settings.spo2PenaltyBelowSD ? -settings.spo2Penalty : 0
            parts.append(Term(
                name: "spo2",
                weight: settings.spo2Penalty,
                term: penalty,
                zScore: zScore,
                raw: reading.value,
                baseline: reading.baseline.center
            ))
        }
        let combined = parts.reduce(0) { $0 + $1.term }

        func percent(_ zValue: Double) -> Double {
            100 * normalCDF(zValue * settings.zScale + settings.zOffset)
        }
        let score = Int(min(100, max(0, (percent(combined) + 0.5).rounded(.down))))
        let contributions = parts.map {
            Contribution(
                name: $0.name,
                rawValue: $0.raw,
                baseline: $0.baseline,
                zScore: $0.zScore,
                weight: $0.weight,
                pointsDelta: percent(combined) - percent(combined - $0.term)
            )
        }

        let baselines = [inputs.lnHRV, inputs.restingHR, inputs.respiratoryRate, inputs.temperature, inputs.spo2].compactMap { $0?.baseline }
        let isCalibrating = baselines.contains { $0.isCalibrating }
        let hrvUsed = inputs.lnHRV != nil && weights.hrv > 0
        let confidence: ScoreConfidence
        if isCalibrating || (hrvUsed && inputs.hrvIsLowConfidence) || (mode == .full && !hrvUsed) {
            confidence = .low
        } else {
            confidence = mode == .full ? .high : .medium
        }
        return RecoveryResult(
            score: score,
            band: band(for: score, config: config),
            mode: mode,
            combinedZ: combined,
            contributions: contributions,
            confidence: confidence,
            isCalibrating: isCalibrating
        )
    }

    /// One input on its way into the combined z-score.
    private struct Term {
        let name: String
        let weight: Double
        /// The signed value the weight multiplies (before renormalising) or its share of the result (after).
        let term: Double
        let zScore: Double
        let raw: Double?
        let baseline: Double?
    }

    public static func band(for score: Int, config: ScoringConfig) -> RecoveryBand {
        if score >= config.recovery.greenFrom { return .green }
        return score >= config.recovery.yellowFrom ? .yellow : .red
    }

    /// Standard normal cumulative distribution.
    static func normalCDF(_ value: Double) -> Double {
        0.5 * (1 + erf(value / 2.0.squareRoot()))
    }
}

/// Recommended strain for today (spec §7.8) and the workload ratio that shifts it (§7.10).
public enum StrainTarget {
    /// Acute:chronic workload ratio from daily strain, oldest first:
    /// `sum(last acute days) ÷ (sum(last chronic days) × acute ÷ chronic)`.
    /// Nil with fewer than `acwrMinDays` days or no chronic load.
    public static func acwr(dailyStrain: [Double], config: ScoringConfig) -> Double? {
        let settings = config.strainTarget
        guard dailyStrain.count >= settings.acwrMinDays else { return nil }
        let chronicDays = min(settings.acwrChronicDays, dailyStrain.count)
        let acute = dailyStrain.suffix(settings.acwrAcuteDays).reduce(0, +)
        let chronic = dailyStrain.suffix(chronicDays).reduce(0, +) * Double(settings.acwrAcuteDays) / Double(chronicDays)
        return chronic > 0 ? acute / chronic : nil
    }

    /// `acwr(dailyStrain:)` over the calendar days before `day`, from the day strain of each
    /// dated row (days with sleep and days with only a workout alike). A date without a row in
    /// that span had no recorded load and counts as zero, so the acute window is always the
    /// last `acwrAcuteDays` dates. The history starts at the earliest dated row.
    public static func acwr(strainByDay: [LocalDay: Double], before day: LocalDay, config: ScoringConfig) -> Double? {
        guard let first = strainByDay.keys.filter({ $0 < day }).min() else { return nil }
        let span = min(day.days(since: first), config.strainTarget.acwrChronicDays)
        let series = (1...span).reversed().map { strainByDay[day.adding(days: -$0)] ?? 0 }
        return acwr(dailyStrain: series, config: config)
    }

    /// The band's range, moved down after a load spike and up after a lull, kept inside the scale.
    public static func range(for band: RecoveryBand, acwr: Double?, config: ScoringConfig) -> ClosedRange<Double> {
        let settings = config.strainTarget
        let base: [Double] = switch band {
        case .green: settings.green
        case .yellow: settings.yellow
        case .red: settings.red
        }
        var shift = 0.0
        if let acwr {
            if acwr > settings.acwrSpikeAbove { shift = settings.acwrSpikeShift }
            if acwr < settings.acwrLowBelow { shift = settings.acwrLowShift }
        }
        let low = Statistics.clamp(base[0] + shift, 0, config.strain.scaleMax)
        let high = Statistics.clamp(base[1] + shift, low, config.strain.scaleMax)
        return low...high
    }
}
