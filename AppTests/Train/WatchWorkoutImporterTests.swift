import CoreModels
import ExerciseLibrary
import Foundation
import Testing
@testable import OpenStrain

@MainActor
@Suite struct WatchWorkoutImporterTests {
    let clock = TestClock()
    let environment: TrainEnvironment

    init() throws {
        let clock = clock
        environment = try TrainEnvironment.inMemory(now: { clock.now })
    }

    private func payload(healthKitUUID: String? = nil) -> WatchWorkoutPayload {
        let start = clock.now.addingTimeInterval(-3600)
        let workout = Workout(
            start: start, end: start.addingTimeInterval(2700), timeZoneID: "UTC", type: .strength,
            averageHeartRate: 110, maxHeartRate: 150, kilocalories: 230
        )
        func set(_ order: Int, _ exercise: String, kg: Double, reps: Int, done: Bool = true) -> WorkoutSet {
            WorkoutSet(
                workoutID: workout.id, exerciseID: exercise, order: order, reps: reps, weightKg: kg, rpe: 8,
                completedAt: done ? start.addingTimeInterval(Double(order + 1) * 240) : nil
            )
        }
        let sets = [
            set(0, TrainFixture.squat, kg: 100, reps: 5), set(1, TrainFixture.bench, kg: 80, reps: 8),
            set(2, TrainFixture.squat, kg: 100, reps: 5), set(3, TrainFixture.bench, kg: 80, reps: 7, done: false),
            set(4, "custom:sled push", kg: 60, reps: 10)
        ]
        return WatchWorkoutPayload(workout: workout, sets: sets, healthKitUUID: healthKitUUID)
    }

    @Test func aWatchWorkoutIsScoredAndStoredLikeOneLoggedOnThePhone() async throws {
        let counter = CallCounter()
        var environment = environment
        environment.workoutsChanged = { counter.record() }
        let payload = payload()
        #expect(try await WatchWorkoutImporter.store(payload, environment: environment) == .saved)
        #expect(counter.count == 1, "the day is re-scored")

        let store = environment.store
        let stored = try #require(try await store.strengthWorkouts(from: .distantPast, to: .distantFuture).first)
        #expect(stored.id == payload.workout.id)
        #expect(stored.averageHeartRate == 110 && stored.kilocalories == 230)
        #expect(stored.muscularLoad == 1)
        let sets = try await store.sets(workoutID: stored.id)
        #expect(sets.count == 4, "the set that was never completed is dropped")
        #expect(sets.map(\.exerciseID) == [TrainFixture.squat, TrainFixture.squat, TrainFixture.bench, "custom:sled push"])
        #expect(sets.map(\.order) == [0, 1, 2, 3])
        let stimulus = try await store.stimulus(from: .distantPast, to: .distantFuture)
        #expect(Set(stimulus.map(\.muscle)).isSuperset(of: [.quads, .chest]))
        #expect(try await store.personalRecords(exerciseID: TrainFixture.squat).isEmpty == false)
    }

    @Test func aSecondDeliveryOfTheSameWorkoutChangesNothing() async throws {
        let counter = CallCounter()
        var environment = environment
        environment.workoutsChanged = { counter.record() }
        let payload = payload()
        #expect(try await WatchWorkoutImporter.store(payload, environment: environment) == .saved)
        #expect(try await WatchWorkoutImporter.store(payload, environment: environment) == .alreadyStored)
        #expect(counter.count == 1)
        #expect(try await environment.store.strengthWorkouts(from: .distantPast, to: .distantFuture).count == 1)
        #expect(try await environment.store.sets(workoutID: payload.workout.id).count == 4)
        #expect(try await environment.store.personalRecords(exerciseID: TrainFixture.squat).count == 4)
    }

    @Test func theAppleHealthIdentifierIsStoredWithTheWorkout() async throws {
        let services = AppServices.inMemory()
        let environment = try #require(TrainEnvironment.live(services))
        let uuid = "5A1D0C3E-0000-4000-8000-000000000001"
        let payload = payload(healthKitUUID: uuid)
        #expect(try await WatchWorkoutImporter.store(payload, environment: environment) == .saved)
        #expect(try await services.workouts.sets(workoutID: payload.workout.id).count == 4, "the sets stay attached")
        let manual = try await services.manualSourceID()
        #expect(try await services.workouts.deleteWorkouts(externalIDs: [uuid], sourceID: manual) == 1)
    }

    @Test func aWatchWorkoutIsMeasuredAgainstEarlierPhoneWorkouts() async throws {
        for _ in 0..<3 {
            let model = TrainFixture.model(environment, clock: clock)
            #expect(await model.applyQuickLog("squat 100x5 rpe 8, bench 80x8 rpe 8"))
            clock.advance(by: 1800)
            _ = try #require(await model.finish())
            clock.advance(by: 86_400)
        }
        let payload = payload()
        #expect(try await WatchWorkoutImporter.store(payload, environment: environment) == .saved)
        let stored = try #require(try await environment.store.strengthWorkouts(
            from: payload.workout.start.addingTimeInterval(-1), to: payload.workout.start.addingTimeInterval(1)
        ).first)
        let load: Double = stored.muscularLoad ?? 0
        #expect(load > 1.2 && load < 2.5, "two squat sets and a custom exercise against one-set sessions: \(load)")
    }

    @Test func entriesKeepTheOrderExercisesFirstAppearIn() {
        let entries = WatchWorkoutImporter.entries(for: payload(), library: environment.library)
        #expect(entries.map(\.exerciseID) == [TrainFixture.squat, TrainFixture.bench, "custom:sled push"])
        #expect(entries.map(\.sets.count) == [2, 1, 1])
        #expect(entries[2].exercise == nil && entries[2].name == "custom:sled push")
        #expect(entries[0].name == "Barbell Squat")
    }
}
