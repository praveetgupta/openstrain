import CoreModels
import Foundation
import Testing
@testable import Storage

@Suite struct WorkoutRepositoryTests {
    private func lift(at minute: Double = 600) -> Workout {
        Workout(
            start: Fixture.at(minute),
            end: Fixture.at(minute + 55),
            timeZoneID: "Asia/Kolkata",
            type: .strength,
            averageHeartRate: 104,
            maxHeartRate: 141,
            kilocalories: 310,
            notes: "Push day",
            strain: 9.8,
            trimp: 41,
            muscularLoad: 1.1
        )
    }

    /// `spec` is (reps, kg, minute the set was completed or nil).
    private func set(
        _ workout: Workout,
        _ exercise: String,
        order: Int,
        _ spec: (reps: Int, kg: Double, doneAt: Double?),
        type: SetType = .working
    ) -> WorkoutSet {
        WorkoutSet(
            workoutID: workout.id,
            exerciseID: exercise,
            order: order,
            setType: type,
            reps: spec.reps,
            weightKg: spec.kg,
            rpe: 8,
            completedAt: spec.doneAt.map(Fixture.at)
        )
    }

    @Test func workoutRoundTrips() async throws {
        let database = try AppDatabase.inMemory()
        let manual = try await Fixture.source(Fixture.manual, in: database)
        let repository = WorkoutRepository(database)
        var workout = lift()
        workout.routineID = UUID()
        try await repository.save(workout, sourceID: manual.id)

        #expect(try await repository.workout(id: workout.id) == Sourced(sourceID: manual.id, value: workout))
        #expect(try await repository.workouts(startingFrom: Fixture.at(0), to: Fixture.at(1440)).map(\.value) == [workout])
        #expect(try await repository.workouts(startingFrom: Fixture.at(601), to: Fixture.at(1440)).isEmpty)
    }

    @Test func sameExternalIDUpdatesTheWorkoutAndKeepsItsSets() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let repository = WorkoutRepository(database)
        let first = lift()
        let storedID = try await repository.save(first, sourceID: watch.id, externalID: "hk-1")
        try await repository.save([set(first, "Barbell_Bench_Press", order: 0, (8, 80, 610))])

        var corrected = lift()
        corrected.kilocalories = 333
        let secondID = try await repository.save(corrected, sourceID: watch.id, externalID: "hk-1")

        #expect(secondID == storedID)
        #expect(try await database.rowCount(in: "workout") == 1)
        #expect(try await repository.workout(id: storedID)?.value.kilocalories == 333)
        #expect(try await repository.sets(workoutID: storedID).count == 1)
    }

    @Test func deletionsReportedByTheSourceRemoveOnlyThoseWorkouts() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let repository = WorkoutRepository(database)
        try await repository.save(lift(at: 100), sourceID: watch.id, externalID: "hk-1")
        try await repository.save(lift(at: 300), sourceID: watch.id, externalID: "hk-2")

        #expect(try await repository.deleteWorkouts(externalIDs: ["hk-1", "unknown"], sourceID: watch.id) == 1)
        #expect(try await repository.workouts(startingFrom: Fixture.at(0), to: Fixture.at(1440)).count == 1)
        #expect(try await repository.deleteWorkouts(externalIDs: [], sourceID: watch.id) == 0)
    }

    @Test func setsComeBackInLoggedOrderAndCanBeEdited() async throws {
        let database = try AppDatabase.inMemory()
        let manual = try await Fixture.source(Fixture.manual, in: database)
        let repository = WorkoutRepository(database)
        let workout = lift()
        try await repository.save(workout, sourceID: manual.id)
        var second = set(workout, "Barbell_Bench_Press", order: 1, (8, 80, 612))
        let warmup = set(workout, "Barbell_Bench_Press", order: 0, (10, 40, 608), type: .warmup)
        try await repository.save([second, warmup])
        #expect(try await repository.sets(workoutID: workout.id) == [warmup, second])

        second.reps = 9
        try await repository.save([second])
        #expect(try await repository.sets(workoutID: workout.id).map(\.reps) == [10, 9])

        try await repository.deleteSet(id: warmup.id)
        #expect(try await repository.sets(workoutID: workout.id) == [second])
    }

    @Test func previousSetsOfAnExerciseAreNewestFirstCompletedOnlyAndLimited() async throws {
        let database = try AppDatabase.inMemory()
        let manual = try await Fixture.source(Fixture.manual, in: database)
        let repository = WorkoutRepository(database)
        let monday = lift(at: 100)
        let wednesday = lift(at: 3000)
        try await repository.save(monday, sourceID: manual.id)
        try await repository.save(wednesday, sourceID: manual.id)
        try await repository.save([
            set(monday, "Barbell_Squat", order: 0, (5, 100, 110)),
            set(monday, "Barbell_Squat", order: 1, (5, 105, 115)),
            set(wednesday, "Barbell_Squat", order: 0, (5, 107.5, 3010)),
            set(wednesday, "Barbell_Squat", order: 1, (5, 110, nil)),
            set(wednesday, "Barbell_Deadlift", order: 2, (3, 140, 3030))
        ])

        let beforeWednesday = try await repository.completedSets(exerciseID: "Barbell_Squat", before: wednesday.start, limit: 10)
        #expect(beforeWednesday.map(\.weightKg) == [105, 100])
        let latestTwo = try await repository.completedSets(exerciseID: "Barbell_Squat", before: Fixture.at(9999), limit: 2)
        #expect(latestTwo.map(\.weightKg) == [107.5, 105])
    }

    @Test func deletingAWorkoutRemovesItsSetsAndStimulusAndUnlinksItsRecords() async throws {
        let database = try AppDatabase.inMemory()
        let manual = try await Fixture.source(Fixture.manual, in: database)
        let repository = WorkoutRepository(database)
        let workout = lift()
        let top = set(workout, "Barbell_Bench_Press", order: 0, (5, 90, 620))
        try await repository.save(workout, sourceID: manual.id)
        try await repository.save([top])
        let chest = MuscleStimulus(workoutID: workout.id, muscle: .chest, stimulus: 3)
        try await repository.replaceStimulus(workoutID: workout.id, with: [chest])
        try await repository.add([
            PersonalRecord(exerciseID: "Barbell_Bench_Press", kind: .weight, value: 90, workoutSetID: top.id, achievedAt: Fixture.at(620))
        ])

        try await repository.deleteWorkout(id: workout.id)

        #expect(try await database.rowCount(in: "workout_set") == 0)
        #expect(try await database.rowCount(in: "muscle_stimulus") == 0)
        let records = try await repository.personalRecords(exerciseID: "Barbell_Bench_Press")
        #expect(records.count == 1)
        #expect(records.first?.workoutSetID == nil)
    }

    @Test func routineRoundTripsAndSavingReplacesItsItems() async throws {
        let database = try AppDatabase.inMemory()
        let repository = WorkoutRepository(database)
        var routine = Routine(name: "push", notes: "Heavy", items: [
            RoutineItem(
                order: 0,
                exerciseID: "Barbell_Bench_Press",
                targetSets: 3,
                targetRepsMin: 6,
                targetRepsMax: 8,
                targetRPE: 8,
                restSeconds: 150
            ),
            RoutineItem(order: 1, exerciseID: "Dips_-_Chest_Version", supersetGroup: 1, targetSets: 3, targetRepsMin: 8, targetRepsMax: 12)
        ])
        try await repository.save(routine)
        try await repository.save(Routine(name: "Legs"))
        let listed = try await repository.routines()
        #expect(listed.map(\.name) == ["Legs", "push"])
        #expect(listed.last == routine)

        routine.name = "Push A"
        routine.items.removeLast()
        try await repository.save(routine)
        let stored = try await repository.routines().first { $0.id == routine.id }
        #expect(stored == routine)
        #expect(try await database.rowCount(in: "routine_item") == 1)

        try await repository.deleteRoutine(id: routine.id)
        #expect(try await repository.routines().map(\.name) == ["Legs"])
        #expect(try await database.rowCount(in: "routine_item") == 0)
    }

    @Test func personalRecordsAreNewestFirstPerExerciseAndInTheFeed() async throws {
        let database = try AppDatabase.inMemory()
        let repository = WorkoutRepository(database)
        try await repository.add([
            PersonalRecord(exerciseID: "Barbell_Squat", kind: .e1rm, value: 120, achievedAt: Fixture.at(10)),
            PersonalRecord(exerciseID: "Barbell_Squat", kind: .repsAtWeight, value: 8, atWeightKg: 100, achievedAt: Fixture.at(30)),
            PersonalRecord(exerciseID: "Barbell_Deadlift", kind: .volumeSession, value: 4200, achievedAt: Fixture.at(20))
        ])
        let squat = try await repository.personalRecords(exerciseID: "Barbell_Squat")
        #expect(squat.map(\.kind) == [.repsAtWeight, .e1rm])
        #expect(squat.first?.atWeightKg == 100)
        #expect(try await repository.recentPersonalRecords(limit: 2).map(\.exerciseID) == ["Barbell_Squat", "Barbell_Deadlift"])
    }

    @Test func stimulusAndFatigueAreReplacedNotAppended() async throws {
        let database = try AppDatabase.inMemory()
        let manual = try await Fixture.source(Fixture.manual, in: database)
        let repository = WorkoutRepository(database)
        let workout = lift()
        try await repository.save(workout, sourceID: manual.id)
        try await repository.replaceStimulus(workoutID: workout.id, with: [
            MuscleStimulus(workoutID: workout.id, muscle: .chest, stimulus: 4),
            MuscleStimulus(workoutID: workout.id, muscle: .triceps, stimulus: 2)
        ])
        let updated = [MuscleStimulus(workoutID: workout.id, muscle: .chest, stimulus: 5.5)]
        try await repository.replaceStimulus(workoutID: workout.id, with: updated)
        #expect(try await repository.stimulus(forWorkoutsStartingFrom: Fixture.at(0), to: Fixture.at(1440)) == updated)
        #expect(try await repository.stimulus(forWorkoutsStartingFrom: Fixture.at(700), to: Fixture.at(1440)).isEmpty)

        try await repository.replaceFatigue(day: Fixture.day, with: [
            MuscleFatigue(day: Fixture.day, muscle: .quads, fatigue: 0.8),
            MuscleFatigue(day: Fixture.day, muscle: .chest, fatigue: 0.4)
        ])
        let today = [MuscleFatigue(day: Fixture.day, muscle: .chest, fatigue: 0.2)]
        try await repository.replaceFatigue(day: Fixture.day, with: today)
        #expect(try await repository.fatigue(day: Fixture.day) == today)
        #expect(try await repository.fatigue(day: Fixture.day.adding(days: 1)).isEmpty)
    }
}
