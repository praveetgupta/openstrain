import CoreModels
import Foundation
import Testing
@testable import OpenStrain

/// After "Delete all data" lane B's screens must not keep, or write with, anything they read before.
@MainActor
@Suite struct DataResetTests {
    let services = AppServices.inMemory()

    private func logWorkout(_ environment: TrainEnvironment) async throws -> WorkoutSummary {
        let model = ActiveWorkoutModel(environment: environment, restTimer: RestTimerModel(feedback: RecordingFeedback()))
        #expect(await model.applyQuickLog("bench 80x8x3"))
        return try #require(await model.finish())
    }

    @Test func theTrainTabIsEmptyAfterADeleteAndAWorkoutSavedAfterwardsGetsAFreshSource() async throws {
        let environment = try #require(TrainEnvironment.live(services))
        _ = try await logWorkout(environment)
        try await environment.store.save(Routine(name: "Push", items: [RoutineItem(order: 0, exerciseID: TrainFixture.bench, targetSets: 3)]))
        let home = TrainHomeModel(environment: environment)
        await home.reload()
        #expect(home.recentWorkouts.count == 1 && home.routines.count == 1 && !home.recentRecords.isEmpty)
        let oldSource = try await services.manualSourceID()

        // A workout that was open during the delete can still be finished: nothing it needs is cached.
        let open = ActiveWorkoutModel(environment: environment, restTimer: RestTimerModel(feedback: RecordingFeedback()))
        #expect(await open.applyQuickLog("squat 100x5"))
        try await services.deleteAllData()
        await home.reload()
        #expect(home.recentWorkouts.isEmpty && home.routines.isEmpty && home.recentRecords.isEmpty)
        #expect(home.errorMessage == nil)

        let summary = try #require(await open.finish())
        let stored = try #require(try await services.workouts.workout(id: summary.workout.id))
        #expect(stored.sourceID != oldSource)
        #expect(try await services.sources.source(id: stored.sourceID) != nil, "the workout's source exists")
        #expect(summary.celebratedRecords.isEmpty, "records from before the delete are gone")
    }

    @Test func theMusclesTargetGoesBackToItsDefault() async throws {
        let environment = try #require(TrainEnvironment.live(services))
        let muscles = MusclesModel(environment: environment)
        await muscles.reload()
        await muscles.setTarget(6...8)
        _ = try await logWorkout(environment)
        await muscles.reload()
        #expect(muscles.target == 6...8 && muscles.hasWorkouts)

        try await services.deleteAllData()
        await muscles.reload()
        #expect(muscles.target == MusclesModel.defaultTarget)
        #expect(!muscles.hasWorkouts)
        #expect(muscles.rows.allSatisfy { $0.weeklySets == 0 && $0.freshness == .fresh })
    }

    @Test func theJournalForgetsItsCycleAndWritesNothingUntilItIsOpenedAgain() async throws {
        let journal = JournalModel(store: LiveJournalStore(database: services.database))
        await journal.reload()
        await journal.answer(JournalDefaults.readiness, 4)
        #expect(journal.readiness == 4)

        try await services.deleteAllData()
        journal.reset()
        #expect(journal.readiness == nil && journal.behaviours.isEmpty && journal.answers.isEmpty)
        await journal.answer(JournalDefaults.readiness, 2)
        #expect(journal.readiness == nil, "without a cycle an answer is not kept")
        #expect(try await services.journal.questions().isEmpty, "nothing was written after the delete")
        #expect(try await services.database.rowCount(in: "cycle") == 0)
        #expect(try await services.database.rowCount(in: "journal_entry") == 0)

        await journal.reload()
        #expect(journal.behaviours.map(\.text) == JournalDefaults.behaviours)
        await journal.answer(JournalDefaults.readiness, 5)
        #expect(journal.readiness == 5)
        #expect(try await services.database.rowCount(in: "journal_entry") > 0)
    }

    @Test func theWeeklyReportIsEmptyAfterADelete() async throws {
        let environment = try #require(TrainEnvironment.live(services))
        _ = try await logWorkout(environment)
        let report = WeeklyReportModel(database: services.database)
        await report.reload()
        #expect(report.workoutCount == 1 && !report.muscles.isEmpty)

        try await services.deleteAllData()
        await report.reload()
        #expect(report.workoutCount == 0 && report.muscles.isEmpty && report.records.isEmpty)
    }
}
