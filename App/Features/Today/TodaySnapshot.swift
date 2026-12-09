import CoreModels
import Foundation
import Scoring
import Storage

/// How today's value of a metric sits against the user's recent values.
enum Trend: String, Equatable, Sendable {
    case above, below, near, unknown

    var symbol: String {
        switch self {
        case .above: "arrow.up"
        case .below: "arrow.down"
        case .near: "equal"
        case .unknown: "minus"
        }
    }

    var text: String {
        switch self {
        case .above: "above your usual"
        case .below: "below your usual"
        case .near: "near your usual"
        case .unknown: "no baseline yet"
        }
    }
}

struct MetricChip: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let valueText: String
    let trend: Trend
}

/// Everything the Today screen shows, read from the stored daily metrics (no scoring on screen).
struct TodaySnapshot: Equatable, Sendable {
    let day: LocalDay
    let timeZoneID: String
    let recovery: Int?
    let band: RecoveryBand?
    let mode: RecoveryMode?
    /// Scored days so far; below the calibration length the scores are still settling.
    let scoredDays: Int
    let isCalibrating: Bool
    let strain: Double?
    let strainTarget: ClosedRange<Double>?
    let sleepPerformance: Double?
    let sleepSeconds: Double?
    let sleepNeedSeconds: Double?
    let chips: [MetricChip]
    let workouts: [Workout]
    let coachLine: String
    let isSampleData: Bool

    /// Builds the snapshot of the newest scored day. Nil when nothing is scored yet.
    static func load(from services: AppServices, config: ScoringConfig) async throws -> TodaySnapshot? {
        guard let latest = try await services.daily.latestSummary() else { return nil }
        let day = latest.cycle.wakeDay
        let history = try await services.daily.summaries(from: day.adding(days: -60), to: day.adding(days: -1))
        let workouts = try await services.workouts
            .workouts(startingFrom: latest.cycle.start, to: latest.cycle.end ?? .distantFuture)
            .map(\.value)
        let metrics = latest.metrics
        let band = metrics.recovery.map { Recovery.band(for: $0, config: config) }
        let strainByDay = Dictionary(
            history.compactMap { row in row.metrics.dayStrain.map { (row.cycle.wakeDay, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let acwr = StrainTarget.acwr(strainByDay: strainByDay, before: day, config: config)
        let target = band.map { StrainTarget.range(for: $0, acwr: acwr, config: config) }
        let scored = history.filter { $0.metrics.recovery != nil }.count + (metrics.recovery == nil ? 0 : 1)
        let isCalibrating = history.count + 1 < config.baseline.calibrationNights
        let bedtime = metrics.sleepNeedSeconds.map {
            SleepScoring.recommendedBedtime(wakeTarget: latest.cycle.start.addingTimeInterval(86_400), needSeconds: $0, latencySeconds: nil, config: config)
        }
        return TodaySnapshot(
            day: day,
            timeZoneID: latest.cycle.timeZoneID,
            recovery: metrics.recovery,
            band: band,
            mode: metrics.recoveryMode,
            scoredDays: scored,
            isCalibrating: isCalibrating,
            strain: metrics.dayStrain,
            strainTarget: target,
            sleepPerformance: metrics.sleepPerformance,
            sleepSeconds: metrics.sleepActualSeconds,
            sleepNeedSeconds: metrics.sleepNeedSeconds,
            chips: chips(for: metrics, history: history.map(\.metrics)),
            workouts: workouts,
            coachLine: CoachLine.make(
                recovery: metrics.recovery,
                band: band,
                target: target,
                sleepSeconds: metrics.sleepActualSeconds,
                bedtime: bedtime.map { Format.time($0, timeZoneID: latest.cycle.timeZoneID) },
                nightsUntilScores: max(0, config.baseline.minNights - history.count),
                isCalibrating: isCalibrating
            ),
            isSampleData: await services.hasSampleData()
        )
    }

    /// The five vitals with an arrow against the median of the previous days.
    static func chips(for metrics: DailyMetrics, history: [DailyMetrics]) -> [MetricChip] {
        func trend(_ value: Double?, _ path: KeyPath<DailyMetrics, Double?>, tolerance: Double) -> Trend {
            let earlier = history.suffix(30).compactMap { $0[keyPath: path] }.sorted()
            guard let value, earlier.count >= 4 else { return .unknown }
            let median = earlier[earlier.count / 2]
            if value > median + tolerance { return .above }
            return value < median - tolerance ? .below : .near
        }
        var chips: [MetricChip] = []
        if let hrv = metrics.hrvMs {
            let label = metrics.hrvMetric == .rmssd ? "HRV (RMSSD)" : "HRV"
            let usual = history.suffix(30).compactMap(\.hrvMs).sorted()
            let tolerance = usual.isEmpty ? 3 : usual[usual.count / 2] * 0.05
            chips.append(MetricChip(id: "hrv", title: label, valueText: "\(Int(hrv.rounded())) ms", trend: trend(hrv, \.hrvMs, tolerance: tolerance)))
        }
        if let rhr = metrics.restingHeartRate {
            let text = "\(Int(rhr.rounded())) bpm"
            chips.append(MetricChip(id: "rhr", title: "Resting HR", valueText: text, trend: trend(rhr, \.restingHeartRate, tolerance: 1.5)))
        }
        if let breathing = metrics.respiratoryRate {
            let text = String(format: "%.1f /min", breathing)
            chips.append(MetricChip(id: "resp", title: "Breathing", valueText: text, trend: trend(breathing, \.respiratoryRate, tolerance: 0.4)))
        }
        if let delta = metrics.temperatureDeltaCelsius {
            let text = String(format: "%+.1f °C", delta)
            let direction: Trend = delta > 0.2 ? .above : (delta < -0.2 ? .below : .near)
            chips.append(MetricChip(id: "temp", title: "Wrist temp", valueText: text, trend: direction))
        }
        if let oxygen = metrics.spo2Percent {
            let text = "\(Int(oxygen.rounded()))%"
            chips.append(MetricChip(id: "spo2", title: "Blood oxygen", valueText: text, trend: trend(oxygen, \.spo2Percent, tolerance: 1)))
        }
        return chips
    }
}

/// The one-line suggestion on Today. Fixed rules, wellness wording only: it never names a
/// condition and never says more than "consider".
enum CoachLine {
    static func make(
        recovery: Int?,
        band: RecoveryBand?,
        target: ClosedRange<Double>?,
        sleepSeconds: Double?,
        bedtime: String?,
        nightsUntilScores: Int,
        isCalibrating: Bool
    ) -> String {
        guard let recovery, let band, let target else {
            let nights = max(1, nightsUntilScores)
            return "Recovery appears after \(nights) more night\(nights == 1 ? "" : "s") of data."
        }
        let suffix = isCalibrating ? " Still calibrating to you." : ""
        switch band {
        case .green:
            return "Recovery \(recovery)%: you are well recovered. Strain \(Format.range(target)) fits today." + suffix
        case .yellow:
            return "Recovery \(recovery)%: a steady day. Aim for strain \(Format.range(target))." + suffix
        case .red:
            let slept = sleepSeconds.map { " after \(Format.duration($0)) of sleep" } ?? ""
            let bed = bedtime.map { " and consider being in bed by \($0)" } ?? ""
            return "Recovery \(recovery)%\(slept): your body may be under extra strain. Keep strain under \(Int(target.upperBound.rounded()))\(bed)." + suffix
        }
    }
}
