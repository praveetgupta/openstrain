import Charts
import CoreModels
import DesignSystem
import Scoring
import SwiftUI

struct StrainDetailView: View {
    let day: LocalDay

    var body: some View {
        DayDetailScreen(day: day, title: "Strain") { detail in
            summary(detail)
            if !detail.heartRate.isEmpty { timeline(detail) }
            zones(detail)
            if !detail.workouts.isEmpty { workouts(detail.workouts) }
            DetailCard(title: "How this is calculated") {
                Text(
                    "Every minute with your heart rate above \(Format.percent(detail.config.cardio.minReserve)) of your reserve adds cardio load, "
                        + "and harder minutes add more. Logged strength sessions add muscular load on top. The total is mapped to a 0–21 scale "
                        + "on which each extra point takes more effort than the last."
                )
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func summary(_ detail: DayDetail) -> some View {
        let score = detail.score
        let strain = score.metrics.dayStrain ?? 0
        let total = score.cardio.trimp + score.muscularLoad
        return VStack(alignment: .leading, spacing: 14) {
            GaugeSummary {
                RingGauge(
                    fraction: strain / detail.config.strain.scaleMax,
                    title: "Day strain",
                    valueText: Format.strain(strain),
                    caption: score.strainTarget.map { "Target \(Format.range($0))" },
                    color: Palette.strain,
                    target: score.strainTarget.map { ($0.lowerBound / detail.config.strain.scaleMax)...($0.upperBound / detail.config.strain.scaleMax) }
                )
            } rows: {
                DetailRow(label: "Cardio load", value: String(format: "%.0f", score.cardio.trimp))
                DetailRow(label: "Muscular load", value: String(format: "%.0f", score.muscularLoad))
                if total > 0 {
                    DetailRow(label: "Share from strength", value: Format.percent(score.muscularLoad / total))
                }
                if let acwr = score.acwr {
                    let spike = acwr > detail.config.strainTarget.acwrSpikeAbove
                    DetailRow(label: "7-day vs 28-day load", value: String(format: "%.2f%@", acwr, spike ? " (spike)" : ""))
                }
            }
        }
    }

    private func timeline(_ detail: DayDetail) -> some View {
        DetailCard(title: "Heart rate") {
            Chart(detail.heartRate, id: \.timestamp) { sample in
                LineMark(x: .value("Time", sample.timestamp), y: .value("bpm", sample.bpm))
                    .foregroundStyle(Palette.strain)
            }
            .chartYScale(domain: 40...max(120, detail.score.zones.maxHR))
            .frame(height: 160)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate through the day")
        }
    }

    private func zones(_ detail: DayDetail) -> some View {
        DetailCard(title: "Time in zones") {
            ForEach(1...5, id: \.self) { zone in
                let minutes = detail.score.cardio.minutesInZone[zone]
                let range = detail.score.zones.range(ofZone: zone)
                DetailRow(
                    label: "Zone \(zone)" + (range.map { "  \(Int($0.lowerBound.rounded()))–\(Int($0.upperBound.rounded())) bpm" } ?? ""),
                    value: Format.duration(minutes * 60)
                )
            }
            let zones = detail.score.zones
            Text("Maximum \(Int(zones.maxHR.rounded())) bpm (\(maxSourceText(zones.maxSource))), resting \(Int(zones.restHR.rounded())) bpm.")
                .font(.caption)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private func workouts(_ workouts: [Workout]) -> some View {
        DetailCard(title: "Workouts") {
            ForEach(workouts) { workout in
                DetailRow(
                    label: "\(workout.type.displayName), \(Format.duration(workout.durationSeconds))",
                    value: workout.strain.map { "Strain \(Format.strain($0))" } ?? "–"
                )
            }
        }
    }

    private func maxSourceText(_ source: HeartRateZones.MaxSource) -> String {
        switch source {
        case .userOverride: "set by you"
        case .observed: "highest seen in 180 days"
        case .ageFormula: "estimated from age"
        case .fallback: "default; add your birth year in Settings"
        }
    }
}
