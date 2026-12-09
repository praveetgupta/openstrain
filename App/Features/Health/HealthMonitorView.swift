import Charts
import DesignSystem
import SwiftUI

/// Health Monitor: the five overnight vitals against the user's own usual range.
struct HealthMonitorView: View {
    @Environment(\.appServices) private var services
    @State private var days = 30
    @State private var series: [VitalSeries]?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RangePicker(days: $days)
                if let problem {
                    Text(problem).foregroundStyle(Palette.textSecondary)
                } else if let series {
                    if series.isEmpty {
                        Text("No overnight data yet. Vitals appear after the first night a device has synced, or with sample data.")
                            .foregroundStyle(Palette.textSecondary)
                    }
                    ForEach(series) { item in
                        VitalCard(series: item)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                Text("The shaded band is your usual range: the middle of your last 30 nights, plus and minus one standard deviation. "
                    + Copy.medicalDisclaimer)
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding()
        }
        .background(Palette.background)
        .navigationTitle("Health Monitor")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) {
            do {
                series = try await HealthMonitor.load(days: days, from: services)
            } catch {
                problem = String(describing: error)
            }
        }
    }
}

/// 7 / 30 / 90 days. A range beyond the free history opens the paywall instead while Pro is locked.
struct RangePicker: View {
    @Binding var days: Int
    @Environment(ProAccess.self) private var pro
    @State private var showsPaywall = false

    var body: some View {
        Picker("Range", selection: $days) {
            ForEach(HealthMonitor.ranges, id: \.self) { range in
                Text(pro.allowsHistory(days: range) ? "\(range) days" : "\(range) days (Pro)").tag(range)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("trends.range")
        .onChange(of: days) { previous, chosen in
            if !pro.allowsHistory(days: chosen) {
                days = previous
                showsPaywall = true
            }
        }
        .sheet(isPresented: $showsPaywall) { PaywallView(highlighted: .unlimitedHistory) }
    }
}

private struct VitalCard: View {
    let series: VitalSeries

    var body: some View {
        DetailCard(title: series.vital.title) {
            if let latest = series.latest {
                HStack(alignment: .firstTextBaseline) {
                    Text(series.vital.text(latest.value)).font(.title3.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Text(series.status.text).font(.footnote).foregroundStyle(Palette.textSecondary)
                }
                if let low = latest.usualLow, let high = latest.usualHigh {
                    Text("Usual: \(series.vital.text(low)) to \(series.vital.text(high))")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            Chart(series.points) { point in
                if let low = point.usualLow, let high = point.usualHigh {
                    AreaMark(x: .value("Day", point.date, unit: .day), yStart: .value("Low", low), yEnd: .value("High", high))
                        .foregroundStyle(Palette.textSecondary.opacity(0.22))
                }
                LineMark(x: .value("Day", point.date, unit: .day), y: .value(series.vital.title, point.value))
                    .foregroundStyle(Palette.strain)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 130)
            // One element with a spoken summary, instead of one tiny element per day.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(series.vital.title) chart, \(series.points.count) days")
            .accessibilityValue(series.spokenSummary)
        }
        .accessibilityIdentifier("vital.\(series.vital.rawValue)")
    }
}

/// Recovery, Day strain and Sleep performance over time, with imported WHOOP scores when present.
struct ScoreTrendsView: View {
    @Environment(\.appServices) private var services
    @State private var days = 30
    @State private var trends: [ScoreTrend]?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RangePicker(days: $days)
                if let problem {
                    Text(problem).foregroundStyle(Palette.textSecondary)
                } else if let trends {
                    if trends.allSatisfy({ $0.ours.isEmpty && $0.imported.isEmpty }) {
                        Text("No scores yet. They appear once a device has synced or sample data is loaded.")
                            .foregroundStyle(Palette.textSecondary)
                    }
                    ForEach(trends.filter { !$0.ours.isEmpty || !$0.imported.isEmpty }) { trend in
                        ScoreTrendCard(trend: trend)
                    }
                    if trends.contains(where: { !$0.imported.isEmpty }) {
                        Text(
                            "\(ScoreTrend.importedLabel) shows the scores from your own WHOOP export, for comparison. "
                                + "OpenStrain computes its scores differently and does not try to reproduce them."
                        )
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                Text(Copy.medicalDisclaimer).font(.footnote).foregroundStyle(Palette.textSecondary)
            }
            .padding()
        }
        .background(Palette.background)
        .navigationTitle("Scores")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) {
            do {
                trends = try await ScoreTrend.load(days: days, from: services)
            } catch {
                problem = String(describing: error)
            }
        }
    }
}

private struct ScoreTrendCard: View {
    let trend: ScoreTrend

    var body: some View {
        DetailCard(title: trend.kind.title) {
            Chart {
                ForEach(trend.ours) { point in
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Score", point.value), series: .value("Source", "OpenStrain"))
                        .foregroundStyle(by: .value("Source", "OpenStrain"))
                }
                ForEach(trend.imported) { point in
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Score", point.value), series: .value("Source", ScoreTrend.importedLabel))
                        .foregroundStyle(by: .value("Source", ScoreTrend.importedLabel))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                }
            }
            .chartForegroundStyleScale(["OpenStrain": Palette.strain, ScoreTrend.importedLabel: Palette.textSecondary])
            .chartLegend(trend.imported.isEmpty ? .hidden : .visible)
            .chartYScale(domain: 0...trend.kind.scaleMax)
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(trend.kind.title) chart, \(trend.ours.count) days")
            .accessibilityValue(trend.spokenSummary)
        }
        .accessibilityIdentifier("trend.\(trend.kind.rawValue)")
    }
}
