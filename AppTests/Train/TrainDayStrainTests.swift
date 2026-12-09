import CoreModels
import Foundation
import Scoring
import Testing
@testable import OpenStrain

/// The Train tab and the daily scores share one database: a logged workout must reach Day Strain.
@MainActor
@Suite struct TrainDayStrainTests {
    /// A fixed Monday noon, so the sample history is the same on every day the test runs.
    static let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func aLoggedWorkoutAddsMuscularLoadToTheDay() async throws {
        let now = Self.now
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 21, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        let before = try #require(try await services.dayScores(now: now).last)

        // The Train tab on the same clock: a workout from half an hour ago until now.
        let clock = TestClock(now.addingTimeInterval(-1800))
        var environment = try #require(TrainEnvironment.live(services))
        environment.now = { clock.now }
        environment.workoutsChanged = { _ = try? await services.rescore(now: now) }
        let model = ActiveWorkoutModel(
            environment: environment, restTimer: RestTimerModel(feedback: RecordingFeedback())
        )
        #expect(await model.applyQuickLog("bench 80x8x3, squat 100x5x3"))
        clock.advance(by: 1800)
        let summary = try #require(await model.finish())
        #expect(summary.trimpEquivalent > 0)
        #expect(summary.strainFromSets == Strain.score(load: summary.trimpEquivalent, config: environment.scoring))
        #expect(summary.strainFromSets > 3 && summary.strainFromSets < 21)
        let storedStrain: Double = try #require(await model.workoutSaved(summary.workout))
        #expect(storedStrain >= summary.strainFromSets - 1e-9, "heart rate can only add to the sets' strain")
        #expect(try await services.workouts.workout(id: summary.workout.id)?.value.strain == storedStrain)

        let after = try #require(try await services.dayScores(now: now).last)
        #expect(after.cycle.wakeDay == before.cycle.wakeDay)
        #expect(abs(after.muscularLoad - before.muscularLoad - summary.trimpEquivalent) < 1e-6)
        let strainBefore: Double = before.metrics.dayStrain ?? 0
        let strainAfter: Double = after.metrics.dayStrain ?? 0
        #expect(strainAfter > strainBefore)
        let stored = try await services.daily.latestSummary()
        #expect(stored?.metrics.dayStrain == after.metrics.dayStrain, "the stored day was re-scored")

        await TrainHomeModel(environment: environment).deleteWorkout(summary.workout)
        let restored = try #require(try await services.dayScores(now: now).last)
        #expect(abs(restored.muscularLoad - before.muscularLoad) < 1e-6)
    }

    /// Someone who only logs workouts by hand: no wearable, no sleep, so Recovery is never known.
    @Test func aManualOnlyUserGetsDayStrainAndUnknownRecoveryIsNotTreatedAsLow() async throws {
        let services = AppServices.inMemory()
        let environment = try #require(TrainEnvironment.live(services))
        func log(_ text: String) async throws -> WorkoutSummary {
            let model = ActiveWorkoutModel(environment: environment, restTimer: RestTimerModel(feedback: RecordingFeedback()))
            #expect(await model.applyQuickLog(text))
            let summary = try #require(await model.finish())
            await model.workoutSaved(summary.workout)
            return summary
        }
        _ = try await log("bench 80x12x3")

        let day = try #require(try await services.daily.latestSummary())
        let strain: Double = day.metrics.dayStrain ?? 0
        #expect(strain > 0, "a day with a workout and no sleep still gets Day Strain")
        #expect(day.metrics.recovery == nil)
        #expect(try await environment.store.recoveryPercent() == nil)

        let second = try await log("bench 80x12x3")
        let suggestion = try #require(second.suggestions.first?.suggestion)
        #expect(suggestion.action == .increase, "unknown Recovery must not turn an earned increase into a hold")
        #expect(suggestion.sets == 3)

        let muscles = MusclesModel(environment: environment)
        await muscles.reload()
        let chest = try #require(muscles.rows.first { $0.muscle == .chest })
        #expect(chest.fatigue > 0 && chest.freshness != .fresh, "the freshness map works without Recovery")
        #expect(muscles.errorMessage == nil)
    }
}
