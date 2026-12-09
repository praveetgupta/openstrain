import CoreModels
import ExerciseLibrary
import Foundation
import Testing
@testable import OpenStrain

/// A workout in progress must survive the app being closed by iOS in the middle of a session.
@MainActor
@Suite struct WorkoutDraftTests {
    let clock = TestClock()
    let environment: TrainEnvironment

    init() throws {
        let clock = clock
        environment = try TrainEnvironment.inMemory(now: { clock.now })
    }

    private func storedDraft() async throws -> ActiveWorkoutDraft? {
        ActiveWorkoutDraft.decode(try await environment.store.setting(ActiveWorkoutDraft.settingKey))
    }

    @Test func theWorkoutInProgressIsKeptAndComesBackAsItWas() async throws {
        let routine = Routine(name: "Push", items: [
            RoutineItem(order: 0, exerciseID: TrainFixture.bench, supersetGroup: 1, targetSets: 2, targetRepsMin: 5,
                        targetRepsMax: 8, restSeconds: 120)
        ])
        let model = TrainFixture.model(environment, clock: clock, routine: routine)
        await model.loadRoutine()
        let bench = try #require(model.entries.first)
        model.update(setID: bench.sets[0].id, in: bench.id) { $0.weightKg = 80; $0.reps = 8; $0.rpe = 8.5 }
        model.toggleCompleted(setID: bench.sets[0].id, in: bench.id)
        #expect(await model.applyQuickLog("squat 100x5, zorblax 20x10"))
        model.toggleSkipped(model.entries[2].id)
        model.notes = "Felt good"
        clock.advance(by: 600)
        await model.saveDraftNow()

        // The app is closed here. A new launch finds the draft.
        let home = TrainHomeModel(environment: environment)
        await home.reload()
        let draft = try #require(home.workoutInProgress)
        #expect(draft.completedSetCount == 2, "the skipped exercise's set does not count")
        #expect(draft.routineName == "Push")

        clock.advance(by: 1200)
        let restored = TrainFixture.model(environment, clock: clock)
        let resumed = ActiveWorkoutModel(environment: environment, restTimer: restored.restTimer, restoring: draft)
        #expect(resumed.startedAt == model.startedAt, "the session keeps its start time")
        #expect(resumed.title == "Push")
        #expect(resumed.notes == "Felt good")
        #expect(resumed.entries == model.entries)
        #expect(resumed.entries[0].exercise?.id == TrainFixture.bench && resumed.entries[2].exercise == nil)
        #expect(resumed.entries[0].repRange == 5...8 && resumed.entries[0].supersetGroup == 1 && resumed.entries[2].isSkipped)
        #expect(resumed.draft == draft)

        let summary = try #require(await resumed.finish())
        #expect(summary.workout.id == draft.workoutID)
        #expect(summary.workout.start == model.startedAt && summary.workout.routineID == routine.id)
        #expect(summary.completedSets == 2)
        #expect(try await storedDraft() == nil, "finishing forgets the draft")
        #expect(try await environment.store.sets(workoutID: summary.workout.id).count == 2)
    }

    @Test func changesAreSavedShortlyAfterwardsWithoutBeingAsked() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        #expect(await model.applyQuickLog("bench 80x8"))
        for _ in 0..<100 where try await storedDraft() == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await storedDraft()?.completedSetCount == 1)

        model.addSet(to: model.entries[0].id)
        for _ in 0..<100 where try await storedDraft()?.entries.first?.sets.count != 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await storedDraft()?.entries.first?.sets.count == 2)
    }

    @Test func discardingOrEmptyingTheWorkoutLeavesNoDraft() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        await model.saveDraftNow()
        #expect(try await storedDraft() == nil, "a workout without exercises is not kept")

        #expect(await model.applyQuickLog("bench 80x8"))
        await model.saveDraftNow()
        #expect(try await storedDraft() != nil)
        model.removeEntry(model.entries[0].id)
        await model.saveDraftNow()
        #expect(try await storedDraft() == nil)

        #expect(await model.applyQuickLog("bench 80x8"))
        await model.saveDraftNow()
        await model.close(removingDraft: true)
        #expect(try await storedDraft() == nil)
        model.addSet(to: model.entries[0].id)
        await model.saveDraftNow()
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await storedDraft() == nil, "a closed workout is never saved again")

        let home = TrainHomeModel(environment: environment)
        try await environment.store.setSetting(ActiveWorkoutDraft.settingKey, to: "not a draft")
        await home.reload()
        #expect(home.workoutInProgress == nil, "unreadable text is ignored")
        try await environment.store.setSetting(ActiveWorkoutDraft.settingKey, to: try model.draft.encoded())
        await home.reload()
        #expect(home.workoutInProgress != nil)
        await home.discardWorkoutInProgress()
        #expect(home.workoutInProgress == nil)
        #expect(try await storedDraft() == nil)
    }

    @Test func deleteAllDataRemovesTheDraft() async throws {
        let services = AppServices.inMemory()
        let environment = try #require(TrainEnvironment.live(services))
        let model = ActiveWorkoutModel(environment: environment, restTimer: RestTimerModel(feedback: RecordingFeedback()))
        #expect(await model.applyQuickLog("bench 80x8"))
        await model.saveDraftNow()
        #expect(try await services.profile.setting(ActiveWorkoutDraft.settingKey) != nil)

        try await services.deleteAllData()
        await model.close(removingDraft: false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await services.profile.setting(ActiveWorkoutDraft.settingKey) == nil)
    }
}
