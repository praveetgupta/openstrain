import CoreModels
import Scoring
import SwiftUI
import Testing
@testable import OpenStrain

@MainActor
@Suite struct TodayFreshnessCardTests {
    private func row(_ muscle: Muscle, _ fatigue: Double, _ state: MuscleFreshnessState) -> MusclesModel.Row {
        MusclesModel.Row(muscle: muscle, weeklySets: 0, status: .under, fatigue: fatigue, freshness: state)
    }

    @Test func theSummaryNamesTheMostTiredMuscles() {
        let rows = [
            row(.quads, 0.1, .fresh), row(.chest, 0.9, .fatigued), row(.triceps, 0.5, .recovering),
            row(.frontDelts, 0.45, .recovering), row(.glutes, 0.75, .fatigued)
        ]
        let summary = FreshnessSummary(rows: rows)
        #expect(summary.headline == "2 fatigued, 2 recovering")
        #expect(summary.detail == "Chest, Glutes")

        let recovering = FreshnessSummary(rows: [row(.lats, 0.4, .recovering), row(.biceps, 0.6, .recovering)])
        #expect(recovering.headline == "2 recovering")
        #expect(recovering.detail == "Biceps, Lats")

        let fresh = FreshnessSummary(rows: [row(.quads, 0.1, .fresh), row(.chest, 0, .fresh)])
        #expect(fresh.headline == "All muscles fresh")
        #expect(fresh.detail == nil)
        #expect(FreshnessSummary.names(["A", "B", "C", "D", "E"], limit: 3) == "A, B, C and 2 more")
        #expect(FreshnessSummary.names(["A", "B", "C"], limit: 3) == "A, B, C")
    }

    @Test func theCardIsAboutOneHundredAndFortyPointsTall() throws {
        let rows = Muscle.allCases.enumerated().map { index, muscle in
            row(muscle, Double(index % 3) * 0.4, [.fresh, .recovering, .fatigued][index % 3])
        }
        let renderer = ImageRenderer(content: FreshnessCardBody(rows: rows).frame(width: 360).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try #require(renderer.uiImage)
        #expect(image.size.width == 360)
        #expect((130...150).contains(image.size.height), "height \(image.size.height)")
    }

    /// The card shows nothing until there is strength training, so its data must load without
    /// the card being on screen: at first use, and again when stored data changes.
    @Test func theFeedLoadsWithoutAViewAndFollowsDataChanges() async throws {
        let services = AppServices.inMemory()
        let feed = try #require(FreshnessFeed.current(for: services))
        #expect(FreshnessFeed.current(for: services) === feed, "one feed per database")
        #expect(!feed.model.hasWorkouts)

        // A workout logged now, not sample data: whether the sample history has a strength
        // workout in the last two weeks depends on the day the test runs.
        let model = ActiveWorkoutModel(environment: feed.environment, restTimer: RestTimerModel(feedback: RecordingFeedback()))
        #expect(await model.applyQuickLog("bench 80x8x3"))
        let summary = try #require(await model.finish())
        await model.workoutSaved(summary.workout)
        for _ in 0..<100 where !feed.model.hasWorkouts {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(feed.model.hasWorkouts, "a workout arrived after the card was first asked for")
        #expect(feed.model.rows.contains { $0.fatigue > 0 })

        try await services.deleteAllData()
        for _ in 0..<100 where feed.model.hasWorkouts {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!feed.model.hasWorkouts)

        let other = AppServices.inMemory()
        #expect(FreshnessFeed.current(for: other) !== feed)
    }
}
