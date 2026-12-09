import CoreModels
import ExerciseLibrary
import Foundation
import Testing

@Suite struct WatchWorkoutPayloadTests {
    private func payload() -> WatchWorkoutPayload {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let workout = Workout(
            start: start, end: start.addingTimeInterval(2700), timeZoneID: "Asia/Kolkata", type: .strength,
            averageHeartRate: 112, maxHeartRate: 148, kilocalories: 240
        )
        let sets = (0..<3).map { index in
            WorkoutSet(
                workoutID: workout.id, exerciseID: "Barbell_Squat", order: index, reps: 5, weightKg: 100,
                rpe: 8, completedAt: start.addingTimeInterval(Double(index + 1) * 300)
            )
        }
        return WatchWorkoutPayload(workout: workout, sets: sets, healthKitUUID: "5A1D0C3E-0000-4000-8000-000000000001")
    }

    @Test func survivesTheTripThroughAUserInfoDictionary() throws {
        let original = payload()
        let userInfo = try original.userInfo()
        #expect(userInfo.keys.sorted() == [WatchWorkoutPayload.userInfoKey])
        #expect(userInfo[WatchWorkoutPayload.userInfoKey] is Data)
        #expect(WatchWorkoutPayload.decode(userInfo: userInfo) == original)
        #expect(original.version == 1)
    }

    @Test func otherDictionariesAndBrokenDataAreIgnored() {
        #expect(WatchWorkoutPayload.decode(userInfo: [:]) == nil)
        #expect(WatchWorkoutPayload.decode(userInfo: ["something": "else"]) == nil)
        #expect(WatchWorkoutPayload.decode(userInfo: [WatchWorkoutPayload.userInfoKey: "text"]) == nil)
        #expect(WatchWorkoutPayload.decode(userInfo: [WatchWorkoutPayload.userInfoKey: Data("{}".utf8)]) == nil)
    }

    @Test func unknownVersionsAndInconsistentWorkoutsAreIgnored() throws {
        var newer = payload()
        newer.version = 2
        #expect(WatchWorkoutPayload.decode(userInfo: try newer.userInfo()) == nil)

        var run = payload()
        run.workout.type = .running
        #expect(WatchWorkoutPayload.decode(userInfo: try run.userInfo()) == nil)

        var backwards = payload()
        backwards.workout.end = backwards.workout.start
        #expect(WatchWorkoutPayload.decode(userInfo: try backwards.userInfo()) == nil)

        var foreignSet = payload()
        foreignSet.sets[0].workoutID = UUID()
        #expect(WatchWorkoutPayload.decode(userInfo: try foreignSet.userInfo()) == nil)

        var noSets = payload()
        noSets.sets = []
        #expect(WatchWorkoutPayload.decode(userInfo: try noSets.userInfo()) != nil, "a session without sets is still a workout")
    }
}
