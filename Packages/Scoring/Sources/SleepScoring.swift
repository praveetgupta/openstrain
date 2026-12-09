import CoreModels
import Foundation

/// How much sleep tonight calls for and where the number comes from (spec §7.4). Seconds.
public struct SleepNeed: Hashable, Sendable {
    public let baseline: Double
    public let strainAdjustment: Double
    public let debtAdjustment: Double
    public let napCredit: Double
    /// `baseline + strainAdjustment + debtAdjustment − napCredit`, kept within the configured bounds.
    public let total: Double
}

/// One earlier night, as far as sleep need is concerned.
public struct SleepHistoryNight: Hashable, Sendable {
    public let asleepSeconds: Double
    /// What that night's need was. Shortfall = max(0, need − asleep).
    public let needSeconds: Double
    /// Strain of the day before that night. Nil when unknown.
    public let precedingDayStrain: Double?

    public init(asleepSeconds: Double, needSeconds: Double, precedingDayStrain: Double?) {
        self.asleepSeconds = asleepSeconds
        self.needSeconds = needSeconds
        self.precedingDayStrain = precedingDayStrain
    }

    public var shortfallSeconds: Double { max(0, needSeconds - asleepSeconds) }
}

/// A sleep period as a start minute of the local day (0..<1440) and a length in minutes.
public struct SleepTiming: Hashable, Sendable {
    public let startMinuteOfDay: Int
    public let lengthMinutes: Int

    public init(startMinuteOfDay: Int, lengthMinutes: Int) {
        self.startMinuteOfDay = ((startMinuteOfDay % 1440) + 1440) % 1440
        self.lengthMinutes = min(max(lengthMinutes, 0), 1440)
    }

    /// The timing of a session on the wall clock of its own time zone (UTC if the zone is
    /// unknown). The length runs from the local bedtime to the local wake time, so a night that
    /// spans a daylight-saving change keeps both clock times: 23:00 to 07:00 is eight hours here
    /// even when seven or nine hours elapsed.
    public init(_ session: SleepSession) {
        let zone = TimeZone(identifier: session.timeZoneID) ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: session.start)
        let clockChange = zone.secondsFromGMT(for: session.end) - zone.secondsFromGMT(for: session.start)
        self.init(
            startMinuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0),
            lengthMinutes: Int(((session.end.timeIntervalSince(session.start) + Double(clockChange)) / 60).rounded())
        )
    }
}

/// Sleep scoring (spec §7.4).
public enum SleepScoring {
    /// The main sleep among sessions that end in the same wake day: the longest one that is not a nap.
    public static func mainSleep(of sessions: [SleepSession]) -> SleepSession? {
        sessions.filter { !$0.isNap }.max { ($0.asleepSeconds, $0.end) < ($1.asleepSeconds, $1.end) }
    }

    /// Debt carried into tonight: the summed shortfall of the previous `debtNights` nights
    /// (`history` is oldest first).
    public static func debt(history: [SleepHistoryNight], config: ScoringConfig) -> Double {
        debt(history[...], config: config)
    }

    private static func debt(_ history: ArraySlice<SleepHistoryNight>, config: ScoringConfig) -> Double {
        history.suffix(config.sleep.debtNights).reduce(0) { $0 + $1.shortfallSeconds }
    }

    /// Baseline need: the user's override, else the median sleep on nights after an easy day with
    /// little debt once `learnAfterNights` such nights exist, else the default (7 h 45 min).
    public static func baselineNeed(history: [SleepHistoryNight], overrideSeconds: Double?, config: ScoringConfig) -> Double {
        let settings = config.sleep
        if let overrideSeconds, overrideSeconds > 0 { return overrideSeconds }
        var qualifying: [Double] = []
        for (index, night) in history.enumerated() {
            let debtBefore = debt(history[..<index], config: config)
            let easyDay = (night.precedingDayStrain ?? 0) <= settings.learnMaxStrain
            if easyDay, debtBefore <= settings.learnMaxDebtMinutes * 60 {
                qualifying.append(night.asleepSeconds)
            }
        }
        guard qualifying.count >= settings.learnAfterNights, let median = Statistics.median(qualifying) else {
            return settings.defaultNeedSeconds
        }
        return Statistics.clamp(median, settings.minNeedSeconds, settings.maxNeedSeconds)
    }

    ///     strainAdj = min(cap, (dayStrain − threshold) × minutesPerPoint)   when dayStrain > threshold
    ///     debtAdj   = min(cap, debtFraction × shortfall of the previous debtNights nights)
    ///     napCredit = min(nap length, napCreditMaxFraction × (strainAdj + debtAdj))
    public static func need(
        history: [SleepHistoryNight],
        dayStrain: Double?,
        napSeconds: Double,
        overrideSeconds: Double?,
        config: ScoringConfig
    ) -> SleepNeed {
        let settings = config.sleep
        let baseline = baselineNeed(history: history, overrideSeconds: overrideSeconds, config: config)
        let strainOver = max(0, (dayStrain ?? 0) - settings.strainThreshold)
        let strainAdjustment = min(settings.strainCapMinutes, strainOver * settings.strainMinutesPerPoint) * 60
        let debtAdjustment = min(settings.debtCapMinutes * 60, settings.debtFraction * debt(history: history, config: config))
        let napCredit = min(max(0, napSeconds), settings.napCreditMaxFraction * (strainAdjustment + debtAdjustment))
        let total = Statistics.clamp(baseline + strainAdjustment + debtAdjustment - napCredit, settings.minNeedSeconds, settings.maxNeedSeconds)
        return SleepNeed(
            baseline: baseline,
            strainAdjustment: strainAdjustment,
            debtAdjustment: debtAdjustment,
            napCredit: napCredit,
            total: total
        )
    }

    /// `min(1, asleep / need)`.
    public static func performance(asleepSeconds: Double, needSeconds: Double) -> Double {
        guard needSeconds > 0, asleepSeconds.isFinite else { return 0 }
        return Statistics.clamp(asleepSeconds / needSeconds, 0, 1)
    }

    /// Mean overlap of tonight's sleep period with each of the previous nights, 0...1.
    ///
    /// Each period is laid on a 24-hour clock at minute resolution. The overlap of two nights is
    /// the minutes both cover divided by the minutes either covers, so a shifted bedtime and a
    /// shorter night both lower it. Nil without previous nights.
    public static func consistency(tonight: SleepTiming, previous: [SleepTiming], config: ScoringConfig) -> Double? {
        let nights = previous.suffix(config.sleep.consistencyNights)
        guard !nights.isEmpty else { return nil }
        let mine = minutes(of: tonight)
        let overlaps = nights.map { night -> Double in
            let theirs = minutes(of: night)
            var both = 0
            var either = 0
            for minute in 0..<1440 {
                if mine[minute] && theirs[minute] { both += 1 }
                if mine[minute] || theirs[minute] { either += 1 }
            }
            return either == 0 ? 0 : Double(both) / Double(either)
        }
        return Statistics.mean(overlaps)
    }

    /// `wake target − need − time to fall asleep`.
    public static func recommendedBedtime(wakeTarget: Date, needSeconds: Double, latencySeconds: Double?, config: ScoringConfig) -> Date {
        wakeTarget.addingTimeInterval(-needSeconds - (latencySeconds ?? config.sleep.defaultLatencySeconds))
    }

    /// The value Recovery uses for sleep: how far performance is from a neutral night, in SDs.
    public static func performanceZ(_ performance: Double, config: ScoringConfig) -> Double {
        let limit = config.baseline.winsorSD
        return Statistics.clamp((performance - config.sleep.performanceCenter) / config.sleep.performanceSD, -limit, limit)
    }

    private static func minutes(of timing: SleepTiming) -> [Bool] {
        var covered = [Bool](repeating: false, count: 1440)
        for offset in 0..<timing.lengthMinutes {
            covered[(timing.startMinuteOfDay + offset) % 1440] = true
        }
        return covered
    }
}
