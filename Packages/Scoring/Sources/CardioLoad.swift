import CoreModels
import Foundation

/// A person's heart-rate range and the five training zones inside it (spec §7.5).
public struct HeartRateZones: Hashable, Sendable {
    public enum MaxSource: String, Hashable, Sendable {
        case userOverride, observed, ageFormula, fallback
    }

    public let maxHR: Double
    public let restHR: Double
    public let maxSource: MaxSource
    /// Lower bound of zones 1...5 as fractions of heart-rate reserve.
    public let lowerBounds: [Double]

    /// HRmax: the user's override; else the highest heart rate seen in the last `observedMaxDays`
    /// if it reaches `observedMinFractionOfTanaka` of the age formula; else Tanaka
    /// (`intercept − slope × age`); else a default. HRrest: override, else baseline, else default.
    public init(profile: UserProfile, age: Int?, observedMax: Double?, baselineRestHR: Double?, config: ScoringConfig) {
        let settings = config.zones
        let tanaka = age.map { settings.tanakaIntercept - settings.tanakaSlope * Double($0) }
        if let override = profile.maxHeartRateOverride, override > 0 {
            maxHR = override
            maxSource = .userOverride
        } else if let observedMax, observedMax >= settings.observedMinFractionOfTanaka * (tanaka ?? settings.defaultMaxHR) {
            maxHR = observedMax
            maxSource = .observed
        } else if let tanaka {
            maxHR = tanaka
            maxSource = .ageFormula
        } else {
            maxHR = settings.defaultMaxHR
            maxSource = .fallback
        }
        let rest = profile.restingHeartRateOverride ?? baselineRestHR ?? settings.defaultRestHR
        // A resting value at or above the maximum would make the reserve meaningless.
        restHR = min(rest, maxHR - 1)
        lowerBounds = settings.lowerBounds
    }

    /// `(bpm − rest) / (max − rest)`, clamped to 0...1.
    public func reserveFraction(_ bpm: Double) -> Double {
        guard bpm.isFinite, maxHR > restHR else { return 0 }
        return min(1, max(0, (bpm - restHR) / (maxHR - restHR)))
    }

    /// 0 below zone 1, else 1...5.
    public func zone(for bpm: Double) -> Int {
        let fraction = reserveFraction(bpm)
        return lowerBounds.lastIndex { fraction >= $0 }.map { $0 + 1 } ?? 0
    }

    /// Heart-rate range of a zone 1...5, in bpm.
    public func range(ofZone zone: Int) -> ClosedRange<Double>? {
        guard (1...lowerBounds.count).contains(zone) else { return nil }
        let low = lowerBounds[zone - 1]
        let high = zone < lowerBounds.count ? lowerBounds[zone] : 1
        return (restHR + low * (maxHR - restHR))...(restHR + high * (maxHR - restHR))
    }
}

/// Cardio load of a period.
public struct CardioLoad: Hashable, Sendable {
    /// Banister TRIMP.
    public let trimp: Double
    /// Minutes below zone 1 (index 0) and in zones 1...5.
    public let minutesInZone: [Double]
    /// Minutes that counted towards TRIMP (heart-rate reserve above `minReserve`).
    public let countedMinutes: Double

    public static let zero = CardioLoad(trimp: 0, minutesInZone: [0, 0, 0, 0, 0, 0], countedMinutes: 0)
}

/// Banister TRIMP (spec §7.6):
///
///     per sample:  minutes × HRr × a × e^(b × HRr)      only when HRr > minReserve
///
/// with (a, b) = (0.64, 1.92) for men, (0.86, 1.67) for women and their average otherwise. A
/// sample stands for the time until the next sample (at most `maxSampleGapSeconds`); the last
/// one stands for `lastSampleSeconds`. Nothing counts outside `from..<to`.
public enum Cardio {
    public static func load(
        _ samples: [HeartRateSample],
        from: Date,
        to: Date,
        zones: HeartRateZones,
        sex: SexForFormulas,
        config: ScoringConfig
    ) -> CardioLoad {
        let settings = config.cardio
        let (coefficientA, coefficientB): (Double, Double) = switch sex {
        case .male: (settings.male.a, settings.male.b)
        case .female: (settings.female.a, settings.female.b)
        case .unspecified: ((settings.male.a + settings.female.a) / 2, (settings.male.b + settings.female.b) / 2)
        }
        let period = samples.filter { $0.timestamp >= from && $0.timestamp < to && $0.bpm.isFinite }.sorted { $0.timestamp < $1.timestamp }
        var trimp = 0.0
        var counted = 0.0
        var minutesInZone = [Double](repeating: 0, count: 6)
        for (index, sample) in period.enumerated() {
            let next = index + 1 < period.count ? period[index + 1].timestamp : nil
            let untilNext = next.map { $0.timeIntervalSince(sample.timestamp) } ?? settings.lastSampleSeconds
            let seconds = min(untilNext, settings.maxSampleGapSeconds, to.timeIntervalSince(sample.timestamp))
            guard seconds > 0 else { continue }
            let minutes = seconds / 60
            let reserve = zones.reserveFraction(sample.bpm)
            minutesInZone[zones.zone(for: sample.bpm)] += minutes
            if reserve > settings.minReserve {
                trimp += minutes * reserve * coefficientA * exp(coefficientB * reserve)
                counted += minutes
            }
        }
        return CardioLoad(trimp: trimp, minutesInZone: minutesInZone, countedMinutes: counted)
    }
}
