import Charts
import CoreModels
import DesignSystem
import Scoring
import SwiftUI

struct RecoveryDetailView: View {
    let day: LocalDay
    @State private var showsMethod = false

    var body: some View {
        DayDetailScreen(day: day, title: "Recovery") { detail in
            if let recovery = detail.score.recovery {
                summary(recovery)
                contributions(recovery)
                history(detail)
                Button("How this is calculated") { showsMethod = true }
                    .accessibilityIdentifier("recovery.method")
                    .sheet(isPresented: $showsMethod) {
                        RecoveryMethodSheet(recovery: recovery, config: detail.config)
                    }
            } else {
                Text("Recovery needs \(detail.config.baseline.minNights) nights of data before it can compare tonight with your usual.")
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func summary(_ recovery: RecoveryResult) -> some View {
        GaugeSummary {
            RingGauge(
                fraction: Double(recovery.score) / 100,
                title: recovery.mode == .lite ? "Recovery (Lite)" : "Recovery",
                valueText: "\(recovery.score)%",
                caption: recovery.band.label,
                color: Palette.color(for: recovery.band)
            )
        } rows: {
            Text("Confidence: \(recovery.confidence.rawValue)").font(.subheadline)
            if recovery.isCalibrating {
                Text("Still calibrating: your baselines have fewer than 14 nights.").font(.footnote).foregroundStyle(Palette.textSecondary)
            }
            if recovery.mode == .lite {
                Text(Copy.recoveryLite).font(.footnote).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func contributions(_ recovery: RecoveryResult) -> some View {
        DetailCard(title: "What moved it") {
            ForEach(recovery.contributions, id: \.name) { part in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(RecoveryCopy.title(part.name))
                        Spacer()
                        Text(RecoveryCopy.points(part.pointsDelta)).monospacedDigit()
                            .foregroundStyle(part.pointsDelta < -0.5 ? Palette.color(for: .red) : Palette.textSecondary)
                    }
                    Text(RecoveryCopy.comparison(part)).font(.caption).foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func history(_ detail: DayDetail) -> some View {
        DetailCard(title: "Last 30 days") {
            Chart(detail.history, id: \.cycle.wakeDay) { item in
                if let value = item.metrics.recovery {
                    BarMark(x: .value("Day", item.cycle.start, unit: .day), y: .value("Recovery", value))
                        .foregroundStyle(Palette.color(for: Recovery.band(for: value, config: detail.config)))
                }
            }
            .chartYScale(domain: 0...100)
            .frame(height: 160)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recovery over the last 30 days")
        }
    }
}

/// Wording for the Recovery inputs.
enum RecoveryCopy {
    static func title(_ name: String) -> String {
        switch name {
        case "hrv": "Heart rate variability"
        case "rhr": "Resting heart rate"
        case "sleep": "Sleep performance"
        case "resp": "Breathing rate"
        case "temp": "Wrist temperature"
        case "spo2": "Blood oxygen"
        default: name
        }
    }

    static func points(_ delta: Double) -> String {
        let rounded = Int(delta.rounded())
        return rounded == 0 ? "0 pts" : String(format: "%+d pts", rounded)
    }

    /// "52 bpm, usual 54 bpm".
    static func comparison(_ part: Contribution) -> String {
        guard let raw = part.rawValue, let baseline = part.baseline else { return "No value" }
        func text(_ value: Double) -> String {
            switch part.name {
            case "hrv": "\(Int(value.rounded())) ms"
            case "rhr": "\(Int(value.rounded())) bpm"
            case "sleep": Format.percent(value)
            case "resp": String(format: "%.1f /min", value)
            case "temp": String(format: "%.1f °C", value)
            case "spo2": "\(Int(value.rounded()))%"
            default: String(format: "%.1f", value)
            }
        }
        return "\(text(raw)), usual \(text(baseline))"
    }
}

struct RecoveryMethodSheet: View {
    let recovery: RecoveryResult
    let config: ScoringConfig
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(explanation)
                }
                Section("Tonight's inputs") {
                    ForEach(recovery.contributions, id: \.name) { part in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(RecoveryCopy.title(part.name)).font(.subheadline.weight(.semibold))
                            Text(RecoveryCopy.comparison(part)).font(.caption)
                            let points = RecoveryCopy.points(part.pointsDelta)
                            // Blood oxygen has no weight: it only takes points away when it is far below usual.
                            let role = part.name == "spo2" ? "counts only when far below usual" : String(format: "weight %.0f%%", part.weight * 100)
                            Text(String(format: "%+.1f SD from your usual · %@ · %@", part.zScore, role, points))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Text("Scoring version \(config.algoVersion). \(Copy.medicalDisclaimer)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("How this is calculated")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var explanation: String {
        let inputs = recovery.mode == .full
            ? "heart rate variability, resting heart rate, sleep performance, breathing rate and wrist temperature"
            : "resting heart rate, sleep performance, breathing rate and wrist temperature"
        return "Each input is compared with your own baseline: the middle of your last 30 nights. "
            + "Recovery combines \(inputs), each with a fixed weight. A typical night lands near 60%. "
            + "Higher variability, a lower resting heart rate and enough sleep raise it; breathing rate or temperature "
            + "away from your usual lower it. Inputs that are missing tonight drop out and the others share their weight."
    }
}
