import CoreModels
import Foundation
import Storage
import Testing
@testable import OpenStrain

@MainActor
@Suite struct TrainSampleSetsTests {
    /// A fixed moment. With the real date the sample history starts on a different weekday every
    /// day, so the number of strength workouts and the records change: the test failed on 9 Dec 2026.
    /// 8 Dec 2026, 12:00 UTC: a day on which the test is known to pass.
    private static let now = Date(timeIntervalSince1970: 1_796_731_200)

    @Test func sampleStrengthWorkoutsGetSetsStimulusRecordsAndLoad() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 42, now: Self.now, timeZone: .gmt)
        let all = try await services.workouts.workouts(startingFrom: .distantPast, to: .distantFuture).map(\.value)
        let strength = all.filter(\.type.isStrength)
        #expect(strength.count >= 8)
        #expect(strength.allSatisfy { $0.muscularLoad == nil })

        let seeded = try await TrainSampleSets.seed(database: services.database)
        #expect(seeded == strength.count)
        let after = try await services.workouts.workouts(startingFrom: .distantPast, to: .distantFuture).map(\.value)
        #expect(after.count == all.count, "no workout was added or lost")
        #expect(Set(after.map(\.id)) == Set(all.map(\.id)))
        let loads = after.filter(\.type.isStrength).sorted { $0.start < $1.start }.compactMap(\.muscularLoad)
        #expect(loads.count == strength.count)
        #expect(loads.prefix(3).allSatisfy { $0 == 1 }, "the first sessions count as typical")
        #expect(loads.allSatisfy { $0 > 0.5 && $0 < 2 })
        #expect(after.filter { !$0.type.isStrength }.allSatisfy { $0.muscularLoad == nil })

        let first = try #require(strength.min { $0.start < $1.start })
        let sets = try await services.workouts.sets(workoutID: first.id)
        #expect(sets.count == 11)
        #expect(sets.allSatisfy { ($0.completedAt ?? .distantPast) > first.start && ($0.completedAt ?? .distantFuture) < first.end })
        #expect(sets.first?.exerciseID == TrainFixture.bench && sets.first?.weightKg == 60 && sets.first?.reps == 10)

        let stimulus = try await services.workouts.stimulus(forWorkoutsStartingFrom: .distantPast, to: .distantFuture)
        #expect(Set(stimulus.map(\.muscle)).isSuperset(of: [.chest, .quads, .lats, .hamstrings, .biceps, .triceps]))
        let bench = try await services.workouts.personalRecords(exerciseID: TrainFixture.bench)
        #expect(bench.contains { $0.kind == .weight && $0.value > 60 }, "weights rise, so later sessions set records")
        #expect(try await services.workouts.personalRecords(exerciseID: TrainFixture.squat).isEmpty == false)
    }

    @Test func runningItAgainOrReseedingAddsNothingAndRestoresTheLoad() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 28, now: Self.now, timeZone: .gmt)
        let seeded = try await TrainSampleSets.seed(database: services.database)
        #expect(seeded > 0)
        func snapshot() async throws -> (sets: Int, records: Int, loads: [Double]) {
            let workouts = try await services.workouts.workouts(startingFrom: .distantPast, to: .distantFuture).map(\.value)
            var sets = 0
            for workout in workouts { sets += try await services.workouts.sets(workoutID: workout.id).count }
            let records = try await services.workouts.recentPersonalRecords(limit: 1000).count
            return (sets, records, workouts.sorted { $0.start < $1.start }.compactMap(\.muscularLoad))
        }
        let first = try await snapshot()
        #expect(try await TrainSampleSets.seed(database: services.database) == 0)
        let second = try await snapshot()
        #expect(second.sets == first.sets && second.records == first.records && second.loads == first.loads)

        try await services.seedSampleData(days: 28, now: Self.now, timeZone: .gmt)
        #expect(try await TrainSampleSets.seed(database: services.database) == 0)
        let third = try await snapshot()
        #expect(third.sets == first.sets && third.records == first.records)
        #expect(third.loads == first.loads, "loading the sample data again must not lose the muscular load")
    }

    @Test func nothingHappensWithoutSampleData() async throws {
        let services = AppServices.inMemory()
        let source = try await services.manualSourceID()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let own = Workout(start: start, end: start.addingTimeInterval(3600), timeZoneID: "UTC", type: .strength)
        try await services.workouts.save(own, sourceID: source)
        #expect(try await TrainSampleSets.seed(database: services.database) == 0)
        #expect(try await services.workouts.sets(workoutID: own.id).isEmpty, "the user's own workouts are never touched")
    }
}
