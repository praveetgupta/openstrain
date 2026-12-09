import CoreModels
import DesignSystem
import Scoring
import Storage
import SwiftUI
import SyncEngine

/// What the Recovery, Strain and Sleep detail screens need for one day.
struct DayDetail: Sendable {
    let score: DayScore
    /// Up to 30 scored days ending with this one, oldest first.
    let history: [DailySummary]
    let config: ScoringConfig
    /// Heart rate of the day's cycle, thinned for drawing.
    let heartRate: [HeartRateSample]
    let workouts: [Workout]

    static func load(day: LocalDay, services: AppServices) async throws -> DayDetail? {
        let config = try ScoringConfig.bundled()
        guard let score = try await services.dayScores().first(where: { $0.cycle.wakeDay == day }) else { return nil }
        let history = try await services.daily.summaries(from: day.adding(days: -29), to: day)
        let end = score.cycle.end ?? Date()
        let samples = try await services.samples
            .fetch(HeartRateSample.self, from: score.cycle.start, to: end, sourceID: score.sourceID)
            .map(\.value)
        let step = max(1, samples.count / 240)
        let thinned = samples.enumerated().filter { $0.offset % step == 0 }.map(\.element)
        let workouts = try await services.workouts.workouts(startingFrom: score.cycle.start, to: end).map(\.value)
        return DayDetail(score: score, history: history, config: config, heartRate: thinned, workouts: workouts)
    }
}

/// Loads a `DayDetail` and hands it to the screen's content, with loading and error states.
struct DayDetailScreen<Content: View>: View {
    let day: LocalDay
    let title: String
    @ViewBuilder let content: (DayDetail) -> Content

    @Environment(\.appServices) private var services
    @State private var detail: DayDetail?
    @State private var problem: String?

    var body: some View {
        Group {
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        content(detail)
                        Text(Copy.medicalDisclaimer)
                            .font(.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .padding()
                }
            } else if let problem {
                ContentUnavailableView("No details for this day", systemImage: "questionmark.circle", description: Text(problem))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                detail = try await DayDetail.load(day: day, services: services)
                if detail == nil { problem = "This day has not been scored." }
            } catch {
                problem = String(describing: error)
            }
        }
    }
}

/// A titled card used by the detail screens.
struct DetailCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A label on the left and a value on the right.
struct DetailRow: View {
    let label: String
    let value: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The value moves under the label at accessibility text sizes instead of squeezing it.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout())
        layout {
            Text(label)
            if !dynamicTypeSize.isAccessibilitySize { Spacer() }
            Text(value).monospacedDigit().foregroundStyle(Palette.textSecondary)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A gauge with rows beside it; the rows go under the gauge at accessibility text sizes.
struct GaugeSummary<Gauge: View, Rows: View>: View {
    @ViewBuilder let gauge: Gauge
    @ViewBuilder let rows: Rows
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 14) {
                gauge
                rows
            }
        } else {
            HStack(spacing: 20) {
                gauge.frame(width: 130)
                VStack(alignment: .leading, spacing: 6) { rows }
            }
        }
    }
}
