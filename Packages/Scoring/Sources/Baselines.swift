import CoreModels
import Foundation

/// One valid night's value of a metric.
public struct NightValue: Hashable, Sendable {
    public let day: LocalDay
    public let value: Double

    public init(day: LocalDay, value: Double) {
        self.day = day
        self.value = value
    }
}

/// A personal baseline of one metric on one day.
public struct BaselineEstimate: Hashable, Sendable {
    /// Robust centre: the median of the window after winsorising.
    public let center: Double
    /// Robust spread: MAD × `madToSD`, never below the metric's floor.
    public let sd: Double
    /// Valid nights the estimate is built from.
    public let nights: Int
    /// True while there are fewer nights than `calibrationNights`: show scores as "calibrating".
    public let isCalibrating: Bool

    public init(center: Double, sd: Double, nights: Int, isCalibrating: Bool) {
        self.center = center
        self.sd = sd
        self.nights = nights
        self.isCalibrating = isCalibrating
    }
}

/// Rolling personal baselines (spec §7.1).
///
///     window  = the latest `windowNights` values with `asOf − maxLookbackDays <= day < asOf`
///     centre₀ = median(window),  sd₀ = max(floor, MAD(window) × madToSD)
///     w       = window clamped to centre₀ ± winsorSD × sd₀
///     centre  = median(w),       sd  = max(floor, MAD(w) × madToSD)
///
/// The scored day itself is excluded, so a value is never compared with a baseline it is part of.
/// For HRV pass ln(HRV); keep SDNN and RMSSD, and each primary source, in separate series.
public enum Baselines {
    /// Returns nil when there are fewer than `minNights` valid nights.
    public static func estimate(
        _ values: [NightValue],
        metric: BaselineMetric,
        asOf day: LocalDay,
        config: ScoringConfig
    ) -> BaselineEstimate? {
        let settings = config.baseline
        let earliest = day.adding(days: -settings.maxLookbackDays)
        let window = values
            .filter { $0.day < day && $0.day >= earliest && $0.value.isFinite }
            .sorted { $0.day < $1.day }
            .suffix(settings.windowNights)
            .map(\.value)
        guard window.count >= settings.minNights else { return nil }

        let floor = settings.sdFloor[metric.rawValue] ?? 0
        func robust(_ sample: [Double]) -> (center: Double, sd: Double) {
            let center = Statistics.median(sample) ?? 0
            let deviation = Statistics.medianAbsoluteDeviation(sample, around: center) ?? 0
            return (center, max(floor, deviation * settings.madToSD))
        }
        let first = robust(window)
        let limit = settings.winsorSD * first.sd
        let winsorised = window.map { Statistics.clamp($0, first.center - limit, first.center + limit) }
        let final = robust(winsorised)
        return BaselineEstimate(
            center: final.center,
            sd: final.sd,
            nights: window.count,
            isCalibrating: window.count < settings.calibrationNights
        )
    }

    /// `(value − centre) / sd`, clamped to ±`winsorSD` so one extreme night cannot swamp a score.
    public static func zScore(of value: Double, against baseline: BaselineEstimate, config: ScoringConfig) -> Double {
        guard baseline.sd > 0, value.isFinite else { return 0 }
        let limit = config.baseline.winsorSD
        return Statistics.clamp((value - baseline.center) / baseline.sd, -limit, limit)
    }
}
