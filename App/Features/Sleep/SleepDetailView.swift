import Charts
import CoreModels
import DesignSystem
import Scoring
import SwiftUI

struct SleepDetailView: View {
    let day: LocalDay

    var body: some View {
        DayDetailScreen(day: day, title: "Sleep") { detail in
            summary(detail)
            hypnogram(detail.score.mainSleep)
            stages(detail.score.mainSleep)
            need(detail)
            DetailCard(title: "How this is calculated") {
                Text(
                    "Sleep performance is time asleep divided by your sleep need, capped at 100%. Need starts from your baseline "
                        + "and grows after a demanding day and after short nights; naps take some of it back. "
                        + "Consistency compares tonight's sleep times with your previous four nights."
                )
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func summary(_ detail: DayDetail) -> some View {
        let metrics = detail.score.metrics
        let sleep = detail.score.mainSleep
        return GaugeSummary {
            RingGauge(
                fraction: metrics.sleepPerformance,
                title: "Sleep performance",
                valueText: metrics.sleepPerformance.map(Format.percent) ?? "–",
                caption: Format.duration(sleep.asleepSeconds),
                color: Palette.sleep
            )
        } rows: {
            let from = Format.time(sleep.start, timeZoneID: sleep.timeZoneID)
            let until = Format.time(sleep.end, timeZoneID: sleep.timeZoneID)
            DetailRow(label: "In bed", value: "\(from)–\(until)")
            if let efficiency = sleep.efficiency {
                DetailRow(label: "Efficiency", value: Format.percent(efficiency))
            }
            if let consistency = metrics.sleepConsistency {
                DetailRow(label: "Consistency", value: Format.percent(consistency))
            }
            if let debt = metrics.sleepDebtSeconds, debt > 0 {
                DetailRow(label: "Sleep debt", value: Format.duration(debt))
            }
        }
    }

    private func hypnogram(_ sleep: SleepSession) -> some View {
        DetailCard(title: "Stages") {
            Chart(Array(sleep.stages.filter { $0.stage != .inBed }.enumerated()), id: \.offset) { item in
                RectangleMark(
                    xStart: .value("Start", item.element.start),
                    xEnd: .value("End", item.element.end),
                    y: .value("Stage", SleepCopy.title(item.element.stage, staged: SleepCopy.hasStages(sleep)))
                )
                .foregroundStyle(SleepCopy.color(item.element.stage))
            }
            .chartYScale(domain: SleepCopy.hasStages(sleep) ? ["Awake", "REM", "Light", "Deep"] : ["Awake", "Asleep"])
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sleep stages through the night")
        }
    }

    private func stages(_ sleep: SleepSession) -> some View {
        DetailCard(title: "Time in each stage") {
            DetailRow(label: "Awake", value: Format.duration(sleep.awakeSeconds))
            if SleepCopy.hasStages(sleep) {
                DetailRow(label: "REM", value: Format.duration(sleep.remSeconds))
                DetailRow(label: "Light", value: Format.duration(sleep.lightSeconds))
                DetailRow(label: "Deep", value: Format.duration(sleep.deepSeconds))
                if sleep.seconds(in: .asleepUnspecified) > 0 {
                    DetailRow(label: "Asleep, stage not known", value: Format.duration(sleep.seconds(in: .asleepUnspecified)))
                }
            } else {
                DetailRow(label: "Asleep", value: Format.duration(sleep.asleepSeconds))
                Text("This device does not share sleep stages (REM, light, deep) with Apple Health, so only asleep and awake are shown.")
                    .font(.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func need(_ detail: DayDetail) -> some View {
        let need = detail.score.sleepNeed
        let sleep = detail.score.mainSleep
        let bedtime = SleepScoring.recommendedBedtime(
            wakeTarget: sleep.end.addingTimeInterval(86_400),
            needSeconds: need.total,
            latencySeconds: sleep.latencySeconds,
            config: detail.config
        )
        return DetailCard(title: "Sleep need") {
            DetailRow(label: "Baseline", value: Format.duration(need.baseline))
            DetailRow(label: "For yesterday's strain", value: "+" + Format.duration(need.strainAdjustment))
            DetailRow(label: "For recent short nights", value: "+" + Format.duration(need.debtAdjustment))
            DetailRow(label: "Nap credit", value: "−" + Format.duration(need.napCredit))
            Divider()
            DetailRow(label: "Total", value: Format.duration(need.total))
            DetailRow(label: "Suggested bedtime tonight", value: Format.time(bedtime, timeZoneID: sleep.timeZoneID))
        }
    }
}

enum SleepCopy {
    /// True when the night has any REM, light or deep interval. Some devices share only asleep and awake.
    static func hasStages(_ sleep: SleepSession) -> Bool {
        sleep.lightSeconds + sleep.deepSeconds + sleep.remSeconds > 0
    }

    /// The chart row of a stage. In a night without stages every asleep interval is "Asleep";
    /// in a staged night a rare unstaged interval is drawn with light sleep.
    static func title(_ stage: SleepStage, staged: Bool = true) -> String {
        switch stage {
        case .awake, .inBed: "Awake"
        case .rem: "REM"
        case .light: "Light"
        case .asleepUnspecified: staged ? "Light" : "Asleep"
        case .deep: "Deep"
        }
    }

    static func color(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake, .inBed: Palette.color(for: .yellow)
        case .rem: Palette.strain
        case .light, .asleepUnspecified: Palette.sleep.opacity(0.6)
        case .deep: Palette.sleep
        }
    }
}
