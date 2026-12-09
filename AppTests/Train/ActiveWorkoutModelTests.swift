import Adapters
import CoreModels
import ExerciseLibrary
import Foundation
import Testing
@testable import OpenStrain

@MainActor
@Suite struct ActiveWorkoutModelTests {
    let clock = TestClock()
    let environment: TrainEnvironment

    init() throws {
        let clock = clock
        environment = try TrainEnvironment.inMemory(now: { clock.now })
    }

    private func exercise(_ id: String) throws -> LibraryExercise {
        try #require(environment.library.exercise(id: id))
    }

    /// Logs one exercise with the given sets, all ticked off, and finishes.
    private func logWorkout(_ exerciseID: String, sets: [(kg: Double?, reps: Int)]) async throws -> WorkoutSummary {
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try exercise(exerciseID))
        let entry = try #require(model.entries.first)
        for (index, values) in sets.enumerated() {
            if index > 0 { model.addSet(to: entry.id) }
            let set = try #require(model.entries.first?.sets[index])
            model.update(setID: set.id, in: entry.id) {
                $0.weightKg = values.kg
                $0.reps = values.reps
            }
            model.toggleCompleted(setID: set.id, in: entry.id)
        }
        clock.advance(by: 1800)
        let summary = try #require(await model.finish())
        clock.advance(by: 86_400)
        return summary
    }

    @Test func aNewWorkoutIsEmptyAndCannotBeFinished() async {
        let model = TrainFixture.model(environment, clock: clock)
        #expect(model.entries.isEmpty)
        #expect(model.completedSetCount == 0)
        #expect(!model.canFinish)
        #expect(await model.finish() == nil)
        #expect(model.title == "Workout")
    }

    @Test func addingAnExerciseGivesOneEmptySetAndMoreSetsCopyTheOneAbove() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try exercise(TrainFixture.bench))
        let entry = try #require(model.entries.first)
        #expect(entry.name == "Barbell Bench Press - Medium Grip")
        #expect(entry.sets.count == 1)
        #expect(entry.sets[0].reps == nil && entry.sets[0].weightKg == nil && !entry.sets[0].isCompleted)

        model.update(setID: entry.sets[0].id, in: entry.id) {
            $0.weightKg = 80
            $0.reps = 8
        }
        model.addSet(to: entry.id)
        let second = try #require(model.entries.first?.sets.last)
        #expect(second.weightKg == 80 && second.reps == 8 && !second.isCompleted)
    }

    @Test func tickingASetStampsItAndStartsTheRestTimer() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try exercise(TrainFixture.bench))
        let entry = try #require(model.entries.first)
        let setID = entry.sets[0].id
        #expect(!model.restTimer.isRunning)

        model.toggleCompleted(setID: setID, in: entry.id)
        #expect(model.entries[0].sets[0].completedAt == clock.now)
        #expect(model.completedSetCount == 1)
        #expect(model.canFinish)
        #expect(model.restTimer.isRunning)
        #expect(model.restTimer.remaining(at: clock.now) == ActiveWorkoutModel.defaultRestSeconds)

        model.toggleCompleted(setID: setID, in: entry.id)
        #expect(model.entries[0].sets[0].completedAt == nil)
        #expect(!model.canFinish)
    }

    @Test func finishingSavesTheWorkoutItsSetsStimulusAndBaselineRecords() async throws {
        let summary = try await logWorkout(TrainFixture.bench, sets: [(80, 8), (80, 8), (80, 7)])
        #expect(summary.completedSets == 3)
        #expect(summary.volumeKg == 80 * 23)
        #expect(summary.normalisedLoad == 1)
        #expect(summary.trimpEquivalent == 60)
        #expect((summary.effectiveSets[.chest] ?? 0) > 2.5)
        #expect((summary.effectiveSets[.triceps] ?? 0) > 1)
        #expect(summary.celebratedRecords.isEmpty)
        #expect(!summary.records.isEmpty)
        #expect(summary.workout.end.timeIntervalSince(summary.workout.start) == 1800)

        let store = environment.store
        let saved = try await store.strengthWorkouts(from: .distantPast, to: .distantFuture)
        #expect(saved.map(\.id) == [summary.workout.id])
        #expect(saved.first?.muscularLoad == 1)
        let sets = try await store.sets(workoutID: summary.workout.id)
        #expect(sets.map(\.order) == [0, 1, 2])
        #expect(sets.map(\.reps) == [8, 8, 7])
        #expect(sets.allSatisfy { $0.exerciseID == TrainFixture.bench && $0.completedAt != nil })
        let stimulus = try await store.stimulus(from: .distantPast, to: .distantFuture)
        #expect(Set(stimulus.map(\.muscle)).isSuperset(of: [.chest, .triceps, .frontDelts]))
        let records = try await store.personalRecords(exerciseID: TrainFixture.bench)
        #expect(Set(records.map(\.kind)) == Set(PersonalRecordKind.allCases))
    }

    @Test func theNextWorkoutShowsLastTimeAndPrefillsFromIt() async throws {
        _ = try await logWorkout(TrainFixture.bench, sets: [(80, 8), (80, 7)])
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try exercise(TrainFixture.bench))
        let entry = try #require(model.entries.first)
        #expect(entry.previousSets.map(\.reps) == [8, 7])
        #expect(entry.sets.first?.weightKg == 80 && entry.sets.first?.reps == 8)
        model.addSet(to: entry.id)
        #expect(model.entries[0].sets[1].reps == 7)
        model.addSet(to: entry.id)
        #expect(model.entries[0].sets[2].reps == 7)
    }

    @Test func beatingAnEarlierWorkoutCelebratesRecordsAndSuggestsTheNextSession() async throws {
        _ = try await logWorkout(TrainFixture.bench, sets: [(80, 12), (80, 12), (80, 12)])
        let better = try await logWorkout(TrainFixture.bench, sets: [(82.5, 12), (82.5, 12), (82.5, 12)])
        let kinds = Set(better.celebratedRecords.map(\.record.kind))
        #expect(kinds.isSuperset(of: [.weight, .e1rm, .volumeSession]))
        #expect(better.celebratedRecords.first { $0.record.kind == .weight }?.previousValue == 80)

        let suggestion = try #require(better.suggestions.first)
        #expect(suggestion.exerciseID == TrainFixture.bench)
        #expect(suggestion.suggestion.action == .increase)
        #expect(suggestion.suggestion.weightKg == 85)
        #expect(suggestion.suggestion.sets == 3)
    }

    @Test func skippedExercisesAndUntickedSetsAreNotSaved() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        await model.addExercise(try exercise(TrainFixture.bench))
        await model.addExercise(try exercise(TrainFixture.squat))
        let bench = model.entries[0]
        let squat = model.entries[1]
        model.update(setID: bench.sets[0].id, in: bench.id) { $0.weightKg = 80; $0.reps = 8 }
        model.toggleCompleted(setID: bench.sets[0].id, in: bench.id)
        model.addSet(to: bench.id)
        model.update(setID: squat.sets[0].id, in: squat.id) { $0.weightKg = 100; $0.reps = 5 }
        model.toggleCompleted(setID: squat.sets[0].id, in: squat.id)
        model.toggleSkipped(squat.id)
        #expect(model.completedSetCount == 1)

        let summary = try #require(await model.finish())
        let sets = try await environment.store.sets(workoutID: summary.workout.id)
        #expect(sets.map(\.exerciseID) == [TrainFixture.bench])
        #expect(summary.effectiveSets[.quads] == nil)
    }

    @Test func exercisesCanBeReorderedRemovedAndSuperset() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        for id in [TrainFixture.bench, TrainFixture.squat, TrainFixture.pullups] {
            await model.addExercise(try exercise(id))
        }
        let ids = model.entries.map(\.id)
        model.moveEntry(ids[2], by: -1)
        #expect(model.entries.map(\.exerciseID) == [TrainFixture.bench, TrainFixture.pullups, TrainFixture.squat])
        model.moveEntry(ids[0], by: -1)
        #expect(model.entries.first?.id == ids[0])

        model.toggleSuperset(ids[0])
        #expect(model.entries[0].supersetGroup == 1 && model.entries[1].supersetGroup == 1)
        #expect(model.entries[2].supersetGroup == nil)
        model.toggleSuperset(ids[0])
        #expect(model.entries[0].supersetGroup == nil)
        model.toggleSuperset(ids[1])
        #expect(model.entries[1].supersetGroup == nil, "the last exercise has nothing to pair with")

        model.removeEntry(ids[2])
        #expect(model.entries.map(\.exerciseID) == [TrainFixture.bench, TrainFixture.squat])
        model.removeSet(setID: model.entries[0].sets[0].id, in: ids[0])
        #expect(model.entries[0].sets.isEmpty)
    }

    @Test func quickLogAddsCompletedSetsAndKeepsWhatItCannotRead() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        #expect(await model.applyQuickLog("bench 80x8x3, rdl 100xx, pull ups 3x10, zorblax 20x10"))
        #expect(model.entries.map(\.exerciseID) == [TrainFixture.bench, TrainFixture.pullups, "custom:zorblax"])
        #expect(model.entries[0].sets.count == 3)
        #expect(model.entries[0].sets.allSatisfy { $0.isCompleted && $0.weightKg == 80 && $0.reps == 8 })
        #expect(model.entries[1].sets.count == 3)
        #expect(model.entries[2].exercise == nil && model.entries[2].name == "zorblax")
        #expect(model.quickLogIssues.map(\.text) == ["rdl 100xx"])
        #expect(model.completedSetCount == 7)
        #expect(!model.restTimer.isRunning)

        #expect(await model.applyQuickLog("bench 85x5"))
        #expect(model.entries.count == 3)
        #expect(model.entries[0].sets.count == 4)
        #expect(model.quickLogIssues.isEmpty)
        #expect(await model.applyQuickLog("???") == false)

        let summary = try #require(await model.finish())
        let sets = try await environment.store.sets(workoutID: summary.workout.id)
        #expect(sets.count == 8)
        #expect(sets.filter { $0.exerciseID == "custom:zorblax" }.count == 1)
    }

    @Test func aRoutineFillsTheWorkoutWithItsTargets() async throws {
        let routine = Routine(name: "Push", items: [
            RoutineItem(order: 1, exerciseID: TrainFixture.pullups, targetSets: 2, restSeconds: 60),
            RoutineItem(order: 0, exerciseID: TrainFixture.bench, supersetGroup: 1, targetSets: 3, targetRepsMin: 5,
                        targetRepsMax: 8, restSeconds: 120)
        ])
        try await environment.store.save(routine)
        let model = TrainFixture.model(environment, clock: clock, routine: routine)
        await model.loadRoutine()
        await model.loadRoutine()
        #expect(model.title == "Push")
        #expect(model.entries.map(\.exerciseID) == [TrainFixture.bench, TrainFixture.pullups])
        #expect(model.entries.map(\.sets.count) == [3, 2])
        #expect(model.entries[0].repRange == 5...8)
        #expect(model.entries[0].supersetGroup == 1)

        let bench = model.entries[0]
        model.toggleCompleted(setID: bench.sets[0].id, in: bench.id)
        #expect(model.restTimer.remaining(at: clock.now) == 120)
        model.update(setID: bench.sets[0].id, in: bench.id) { $0.weightKg = 60; $0.reps = 8 }
        let summary = try #require(await model.finish())
        #expect(summary.workout.routineID == routine.id)
        #expect(summary.suggestions.first?.suggestion.repRange == 5...8)
        #expect(summary.suggestions.first?.suggestion.sets == 3)
    }

    @Test func aTypicalSessionIsMeasuredAgainstEarlierOnes() async throws {
        for _ in 0..<3 {
            _ = try await logWorkout(TrainFixture.bench, sets: [(80, 8), (80, 8)])
        }
        let bigger = try await logWorkout(TrainFixture.bench, sets: [(80, 8), (80, 8), (80, 8), (80, 8)])
        #expect(abs(bigger.normalisedLoad - 2) < 1e-9)
        #expect(bigger.trimpEquivalent == 120)
    }

    @Test func savingToHealthReportsWhatHappened() async throws {
        let summary = try await logWorkout(TrainFixture.bench, sets: [(80, 8)])
        func outcome(_ result: Result<String?, FakeHealthExporter.Failure>) async -> ActiveWorkoutModel.HealthSaveOutcome {
            var environment = environment
            environment.healthExporter = FakeHealthExporter(result: result)
            return await TrainFixture.model(environment, clock: clock).saveToHealth(summary.workout)
        }
        #expect(await TrainFixture.model(environment, clock: clock).saveToHealth(summary.workout) == .unavailable)
        #expect(await outcome(.success(nil)) == .unavailable)
        #expect(await outcome(.failure(FakeHealthExporter.Failure())) == .failed)
        #expect(await outcome(.success("health-workout-1")) == .saved)
        let sets = try await environment.store.sets(workoutID: summary.workout.id)
        #expect(sets.count == 1, "marking the workout as saved keeps its sets")
    }

    @Test func notesAreSavedTrimmedAndEmptyNotesAreNotStored() async throws {
        let model = TrainFixture.model(environment, clock: clock)
        #expect(await model.applyQuickLog("bench 80x8"))
        model.notes = "  Felt strong.\n"
        let summary = try #require(await model.finish())
        #expect(summary.workout.notes == "Felt strong.")
        let stored = try await environment.store.strengthWorkouts(from: .distantPast, to: .distantFuture)
        #expect(stored.first?.notes == "Felt strong.")

        clock.advance(by: 86_400)
        let blank = TrainFixture.model(environment, clock: clock)
        #expect(await blank.applyQuickLog("bench 80x8"))
        blank.notes = "   "
        #expect(try #require(await blank.finish()).workout.notes == nil)
    }

    @Test func savingOrDeletingAWorkoutAsksTheAppToRescore() async throws {
        let counter = CallCounter()
        var environment = environment
        environment.workoutsChanged = { counter.record() }

        let model = TrainFixture.model(environment, clock: clock)
        #expect(await model.applyQuickLog("bench 80x8"))
        let summary = try #require(await model.finish())
        #expect(counter.count < 1, "finishing alone does not block on scoring")
        let scored = await model.workoutSaved(summary.workout)
        #expect(counter.count == 1)
        #expect(scored == nil, "no day is scored in this database, so there is no stored Strain")

        let home = TrainHomeModel(environment: environment)
        await home.deleteWorkout(summary.workout)
        #expect(counter.count == 2)
        #expect(home.recentWorkouts.isEmpty)
    }

    @Test func bodyweightExercisesSayWhenTheDefaultWeightWasUsed() async throws {
        let summary = try await logWorkout(TrainFixture.pullups, sets: [(nil, 10)])
        #expect(summary.usedDefaultBodyweight)
        #expect((summary.effectiveSets[.lats] ?? 0) > 0)
    }
}
