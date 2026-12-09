import CoreModels
import ExerciseLibrary
import Foundation
import Scoring
import Testing
@testable import OpenStrain

@MainActor
@Suite struct MusclesModelTests {
    let clock = TestClock()
    let environment: TrainEnvironment

    init() throws {
        let clock = clock
        environment = try TrainEnvironment.inMemory(now: { clock.now })
    }

    /// Logs `sets` sets of one exercise at RPE 10 (so each counts exactly one effective set).
    private func log(_ exerciseID: String, sets: Int) async throws {
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try #require(environment.library.exercise(id: exerciseID)))
        let entry = try #require(model.entries.first)
        for index in 0..<sets {
            if index > 0 { model.addSet(to: entry.id) }
            let set = try #require(model.entries.first?.sets[index])
            model.update(setID: set.id, in: entry.id) {
                $0.weightKg = 60
                $0.reps = 8
                $0.rpe = 10
            }
            model.toggleCompleted(setID: set.id, in: entry.id)
        }
        clock.advance(by: 1800)
        _ = try #require(await model.finish())
    }

    private func row(_ model: MusclesModel, _ muscle: Muscle) throws -> MusclesModel.Row {
        try #require(model.rows.first { $0.muscle == muscle })
    }

    @Test func withoutWorkoutsEveryMuscleIsFreshAndUnderTarget() async throws {
        let model = MusclesModel(environment: environment)
        await model.reload()
        #expect(model.rows.map(\.muscle) == Muscle.allCases)
        #expect(model.rows.allSatisfy { $0.weeklySets == 0 && $0.status == .under && $0.freshness == .fresh })
        #expect(!model.hasWorkouts)
        #expect(model.target == 10...20)
    }

    @Test func weeklySetsAddUpAcrossWorkoutsAndOldOnesDropOut() async throws {
        try await log(TrainFixture.bench, sets: 6)
        clock.advance(by: 3 * 86_400)
        try await log(TrainFixture.bench, sets: 6)
        let model = MusclesModel(environment: environment)
        await model.reload()
        #expect(try row(model, .chest).weeklySets == 12)
        #expect(try row(model, .chest).status == .onTarget)
        #expect(try row(model, .triceps).weeklySets == 6)
        #expect(try row(model, .triceps).status == .under)
        #expect(try row(model, .quads).weeklySets == 0)
        #expect(model.hasWorkouts)

        clock.advance(by: 5 * 86_400)
        await model.reload()
        #expect(try row(model, .chest).weeklySets == 6, "the first workout is now more than 7 days old")
    }

    @Test func freshnessFollowsTheTimeSinceTheWorkout() async throws {
        try await log(TrainFixture.bench, sets: 9)
        let model = MusclesModel(environment: environment)
        await model.reload()
        #expect(try row(model, .chest).freshness == .fatigued)
        #expect(try row(model, .quads).freshness == .fresh)

        clock.advance(by: 48 * 3600)
        await model.reload()
        #expect(try row(model, .chest).freshness == .recovering)
        #expect(abs(try row(model, .chest).fatigue - 0.9 * exp(-48.0 / 60)) < 1e-9)

        clock.advance(by: 48 * 3600)
        await model.reload()
        #expect(try row(model, .chest).freshness == .fresh)
    }

    @Test func theTargetCanBeChangedAndIsRemembered() async throws {
        try await log(TrainFixture.bench, sets: 6)
        let model = MusclesModel(environment: environment)
        await model.reload()
        #expect(try row(model, .chest).status == .under)

        await model.setTarget(4...5)
        #expect(model.target == 4...5)
        #expect(try row(model, .chest).status == .over)
        await model.setTarget(6...8)
        #expect(try row(model, .chest).status == .onTarget)

        let reopened = MusclesModel(environment: environment)
        await reopened.reload()
        #expect(reopened.target == 6...8)

        await model.setTarget(0...99)
        #expect(model.target == 1...40, "the band is kept inside its bounds")
    }

    @Test func targetTextIsParsedStrictly() {
        #expect(MusclesModel.parseTarget("10-20") == 10...20)
        #expect(MusclesModel.parseTarget("20-10") == nil)
        #expect(MusclesModel.parseTarget("0-20") == nil)
        #expect(MusclesModel.parseTarget("ten") == nil)
        #expect(WeeklyVolumeStatus(sets: 9.9, target: 10...20) == .under)
        #expect(WeeklyVolumeStatus(sets: 10, target: 10...20) == .onTarget)
        #expect(WeeklyVolumeStatus(sets: 20, target: 10...20) == .onTarget)
        #expect(WeeklyVolumeStatus(sets: 20.1, target: 10...20) == .over)
    }
}
