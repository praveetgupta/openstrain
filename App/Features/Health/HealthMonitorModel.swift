import CoreModels
import Foundation
import Storage

/// The five overnight vitals of the Health Monitor.
enum Vital: String, CaseIterable, Identifiable, Sendable {
    case hrv, restingHR, respiratoryRate, spo2, temperature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hrv: "Heart rate variability"
        case .restingHR: "Resting heart rate"
        case .respiratoryRate: "Breathing rate"
        case .spo2: "Blood oxygen"
        case .temperature: "Wrist temperature"
        }
    }

    var baselineMetric: BaselineMetric {
        switch self {
        case .hrv: .lnHRV
        case .restingHR: .restingHeartRate
        case .respiratoryRate: .respiratoryRate
        case .spo2: .spo2
        case .temperature: .wristTemperature
        }
    }

    func value(in metrics: DailyMetrics) -> Double? {
        switch self {
        case .hrv: metrics.hrvMs
        case .restingHR: metrics.restingHeartRate
        case .respiratoryRate: metrics.respiratoryRate
        case .spo2: metrics.spo2Percent
        case .temperature: metrics.temperatureDeltaCelsius
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .hrv: "\(Int(value.rounded())) ms"
        case .restingHR: "\(Int(value.rounded())) bpm"
        case .respiratoryRate: String(format: "%.1f /min", value)
        case .spo2: String(format: "%.0f%%", value)
        case .temperature: String(format: "%+.1f °C", value)
        }
    }
}

/// One night's value of a vital with the usual range of that morning (baseline ± 1 SD).
struct VitalPoint: Equatable, Identifiable, Sendable {
    let day: LocalDay
    let value: Double
    let usualLow: Double?
    let usualHigh: Double?

    var id: LocalDay { day }
    /// Midnight UTC of the day: the x position on a chart.
    var date: Date { day.start(in: .gmt) ?? .distantPast }
}

enum VitalStatus: String, Equatable, Sendable {
    case withinUsual, above, below, noBaseline

    /// Wellness wording only: where the number sits against the user's own range.
    var text: String {
        switch self {
        case .withinUsual: "Within your usual range"
        case .above: "Above your usual range"
        case .below: "Below your usual range"
        case .noBaseline: "Building your usual range"
        }
    }
}

struct VitalSeries: Equatable, Identifiable, Sendable {
    let vital: Vital
    let points: [VitalPoint]

    var id: String { vital.id }
    var latest: VitalPoint? { points.last }

    /// What VoiceOver says for the chart: "Lowest 44 ms, highest 61 ms, latest 48 ms."
    var spokenSummary: String {
        guard let low = points.map(\.value).min(), let high = points.map(\.value).max(), let latest else { return "No values" }
        return "Lowest \(vital.text(low)), highest \(vital.text(high)), latest \(vital.text(latest.value))."
    }

    var status: VitalStatus {
        guard let latest, let low = latest.usualLow, let high = latest.usualHigh else { return .noBaseline }
        if latest.value > high { return .above }
        return latest.value < low ? .below : .withinUsual
    }
}

enum HealthMonitor {
    static let ranges = [7, 30, 90]

    /// Series for every vital that has at least one value in the stored days.
    ///
    /// The usual range of a day is the baseline stored for that morning: centre ± 1 SD. HRV
    /// baselines are kept in ln(ms), so their range is exp(centre ± SD), matched to the day's
    /// HRV metric (SDNN and RMSSD are never compared). Temperature is shown as the difference
    /// from baseline, so its range is ± SD around zero.
    static func series(summaries: [DailySummary], baselines: [BaselineMetric: [Baseline]]) -> [VitalSeries] {
        Vital.allCases.compactMap { vital in
            let rows = baselines[vital.baselineMetric] ?? []
            let points: [VitalPoint] = summaries.compactMap { summary in
                guard let value = vital.value(in: summary.metrics) else { return nil }
                let baseline = rows.last { row in
                    row.asOf == summary.cycle.wakeDay && (vital != .hrv || row.hrvMetric == summary.metrics.hrvMetric)
                }
                let range = baseline.map { usualRange(for: vital, baseline: $0) }
                return VitalPoint(day: summary.cycle.wakeDay, value: value, usualLow: range?.lowerBound, usualHigh: range?.upperBound)
            }
            return points.isEmpty ? nil : VitalSeries(vital: vital, points: points)
        }
    }

    static func usualRange(for vital: Vital, baseline: Baseline) -> ClosedRange<Double> {
        switch vital {
        case .hrv: exp(baseline.mean - baseline.sd)...exp(baseline.mean + baseline.sd)
        case .temperature: -baseline.sd...baseline.sd
        case .restingHR, .respiratoryRate, .spo2: (baseline.mean - baseline.sd)...(baseline.mean + baseline.sd)
        }
    }

    static func load(days: Int, from services: AppServices) async throws -> [VitalSeries] {
        guard let latest = try await services.daily.latestSummary() else { return [] }
        let end = latest.cycle.wakeDay
        let start = end.adding(days: -(days - 1))
        let summaries = try await services.daily.summaries(from: start, to: end)
        var baselines: [BaselineMetric: [Baseline]] = [:]
        for vital in Vital.allCases {
            baselines[vital.baselineMetric] = try await services.daily.baselines(vital.baselineMetric, from: start, to: end)
        }
        return series(summaries: summaries, baselines: baselines)
    }
}

/// Our daily scores next to the scores imported from the user's own WHOOP export.
struct ScoreTrend: Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case recovery, strain, sleep

        var title: String {
            switch self {
            case .recovery: "Recovery"
            case .strain: "Day strain"
            case .sleep: "Sleep performance"
            }
        }

        /// The top of the chart's scale.
        var scaleMax: Double {
            switch self {
            case .recovery, .sleep: 100
            case .strain: 21
            }
        }
    }

    struct Point: Equatable, Identifiable, Sendable {
        let day: LocalDay
        let value: Double

        var id: LocalDay { day }
        var date: Date { day.start(in: .gmt) ?? .distantPast }
    }

    static let importedLabel = "WHOOP (imported)"

    let kind: Kind
    let ours: [Point]
    let imported: [Point]

    var id: String { kind.rawValue }

    /// What VoiceOver says for the chart.
    var spokenSummary: String {
        func text(_ value: Double) -> String { kind == .strain ? Format.strain(value) : "\(Int(value.rounded()))" }
        guard let low = ours.map(\.value).min(), let high = ours.map(\.value).max(), let latest = ours.last else {
            return imported.isEmpty ? "No values" : "\(imported.count) days of imported scores."
        }
        let own = "Lowest \(text(low)), highest \(text(high)), latest \(text(latest.value))."
        return imported.isEmpty ? own : own + " \(imported.count) days of imported scores are also shown."
    }

    static func trends(summaries: [DailySummary], imported: [ImportedDayScore]) -> [ScoreTrend] {
        Kind.allCases.map { kind in
            let ours: [Point] = summaries.compactMap { summary in
                let value: Double? = switch kind {
                case .recovery: summary.metrics.recovery.map(Double.init)
                case .strain: summary.metrics.dayStrain
                case .sleep: summary.metrics.sleepPerformance.map { $0 * 100 }
                }
                return value.map { Point(day: summary.cycle.wakeDay, value: $0) }
            }
            let theirs: [Point] = imported.compactMap { score in
                let value: Double? = switch kind {
                case .recovery: score.recovery
                case .strain: score.dayStrain
                case .sleep: score.sleepPerformance.map { $0 * 100 }
                }
                return value.map { Point(day: score.day, value: $0) }
            }
            return ScoreTrend(kind: kind, ours: ours, imported: theirs)
        }
    }

    /// The last `days` days ending with the newest scored or imported day.
    static func load(days: Int, from services: AppServices) async throws -> [ScoreTrend] {
        let far = LocalDay(year: 1970, month: 1, day: 1)
        let newestOurs = try await services.daily.latestSummary()?.cycle.wakeDay
        let allImported = try await services.daily.importedScores(from: far, to: LocalDay(year: 9999, month: 1, day: 1), source: .whoopExport)
        guard let end = [newestOurs, allImported.last?.day].compactMap({ $0 }).max() else { return [] }
        let start = end.adding(days: -(days - 1))
        let summaries = try await services.daily.summaries(from: start, to: end)
        return trends(summaries: summaries, imported: allImported.filter { $0.day >= start && $0.day <= end })
    }
}
