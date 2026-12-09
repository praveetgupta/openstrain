import CoreModels
import Foundation
import Testing
@testable import Storage

@Suite struct SampleRepositoryTests {
    private func roundTrip<S: StorableSample>(_ samples: [S]) async throws -> [S] {
        let database = try AppDatabase.inMemory()
        let source = try await Fixture.source(Fixture.watch, in: database)
        let repository = SampleRepository(database)
        #expect(try await repository.insert(samples, sourceID: source.id) == samples.count)
        #expect(try await repository.count(S.self) == samples.count)
        return try await repository.fetch(S.self, from: Fixture.at(-10_000), to: Fixture.at(10_000)).map(\.value)
    }

    @Test func everySampleTypeRoundTrips() async throws {
        let now = Fixture.at(30)
        let later = Fixture.at(31)
        let day = Fixture.day
        let hr = [
            HeartRateSample(timestamp: now, bpm: 61.5, context: .sleep),
            HeartRateSample(timestamp: later, bpm: 140, context: .workout)
        ]
        #expect(try await roundTrip(hr) == hr)
        let hrv = [HRVSample(timestamp: now, valueMs: 48.2, metric: .sdnn, context: .sleep)]
        #expect(try await roundTrip(hrv) == hrv)
        let beats = [RRInterval(timestamp: now, ms: 980), RRInterval(timestamp: later, ms: 1012.5)]
        #expect(try await roundTrip(beats) == beats)
        let resting = [RestingHeartRate(day: day, timestamp: now, bpm: 52, method: .device)]
        #expect(try await roundTrip(resting) == resting)
        let breathing = [RespiratoryRateSample(timestamp: now, breathsPerMinute: 14.5, context: .sleep)]
        #expect(try await roundTrip(breathing) == breathing)
        let oxygen = [SpO2Sample(timestamp: now, percent: 97)]
        #expect(try await roundTrip(oxygen) == oxygen)
        let temperature = [WristTemperatureSample(day: day, timestamp: now, celsius: 35.9, kind: .absolute)]
        #expect(try await roundTrip(temperature) == temperature)
        let fitness = [VO2MaxSample(timestamp: now, mlPerKgMin: 44.1)]
        #expect(try await roundTrip(fitness) == fitness)
        let steps = [StepCountSample(start: now, end: later, count: 82)]
        #expect(try await roundTrip(steps) == steps)
        let energy = [ActiveEnergySample(start: now, end: later, kilocalories: 6.4)]
        #expect(try await roundTrip(energy) == energy)
        let mass = [BodyMassSample(timestamp: now, kilograms: 72.3)]
        #expect(try await roundTrip(mass) == mass)
    }

    @Test func repeatsFromTheSameSourceAreSkippedAndOtherSourcesAreKept() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SampleRepository(database)
        let samples = (0..<3).map { HeartRateSample(timestamp: Fixture.at(Double($0)), bpm: 60 + Double($0)) }

        #expect(try await repository.insert(samples, sourceID: watch.id) == 3)
        #expect(try await repository.insert(samples, sourceID: watch.id) == 0)
        #expect(try await repository.insert(samples, sourceID: band.id) == 3)
        #expect(try await repository.count(HeartRateSample.self) == 6)
        #expect(try await repository.insert([HeartRateSample](), sourceID: watch.id) == 0)
    }

    @Test func fetchRangeIsHalfOpenSortedAndFilterableBySource() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SampleRepository(database)
        try await repository.insert([3, 1, 2, 0].map { HeartRateSample(timestamp: Fixture.at($0), bpm: 60 + $0) }, sourceID: watch.id)
        try await repository.insert([HeartRateSample(timestamp: Fixture.at(1.5), bpm: 99)], sourceID: band.id)

        let all = try await repository.fetch(HeartRateSample.self, from: Fixture.at(1), to: Fixture.at(3))
        #expect(all.map(\.value.bpm) == [61, 99, 62])
        let watchOnly = try await repository.fetch(HeartRateSample.self, from: Fixture.at(1), to: Fixture.at(3), sourceID: watch.id)
        #expect(watchOnly.map(\.value.bpm) == [61, 62])
        #expect(watchOnly.allSatisfy { $0.sourceID == watch.id })
    }

    @Test func dayKeyedSamplesAreReplacedByANewerValue() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let repository = SampleRepository(database)
        let day = Fixture.day
        let first = RestingHeartRate(day: day, timestamp: Fixture.at(300), bpm: 54, method: .overnightLowest)
        let recomputed = RestingHeartRate(day: day, timestamp: Fixture.at(360), bpm: 51, method: .overnightLowest)
        let fromDevice = RestingHeartRate(day: day, timestamp: Fixture.at(400), bpm: 56, method: .device)
        for value in [first, recomputed, fromDevice] {
            try await repository.insert([value], sourceID: watch.id)
        }

        let stored = try await repository.fetch(RestingHeartRate.self, from: Fixture.at(0), to: Fixture.at(1000)).map(\.value)
        #expect(stored.map(\.bpm) == [51, 56])
        #expect(stored.map(\.method) == [.overnightLowest, .device])
    }

    @Test func timeRangeCoversStoredSamplesAndIsNilWhenEmpty() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let repository = SampleRepository(database)
        #expect(try await repository.timeRange(HeartRateSample.self) == nil)
        try await repository.insert([5, 2, 9].map { HeartRateSample(timestamp: Fixture.at($0), bpm: 60) }, sourceID: watch.id)
        #expect(try await repository.timeRange(HeartRateSample.self) == Fixture.at(2)...Fixture.at(9))
    }
}

@Suite struct SleepRepositoryTests {
    private func night(startMinute: Double = 0, nap: Bool = false) -> SleepSession {
        SleepSession(
            start: Fixture.at(startMinute),
            end: Fixture.at(startMinute + 480),
            timeZoneID: "Asia/Kolkata",
            isNap: nap,
            stages: [
                SleepStageInterval(start: Fixture.at(startMinute), end: Fixture.at(startMinute + 20), stage: .awake),
                SleepStageInterval(start: Fixture.at(startMinute + 20), end: Fixture.at(startMinute + 200), stage: .light),
                SleepStageInterval(start: Fixture.at(startMinute + 200), end: Fixture.at(startMinute + 290), stage: .deep),
                SleepStageInterval(start: Fixture.at(startMinute + 290), end: Fixture.at(startMinute + 480), stage: .rem)
            ]
        )
    }

    @Test func sessionRoundTripsWithItsStages() async throws {
        let database = try AppDatabase.inMemory()
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SleepRepository(database)
        let session = night()
        try await repository.save(session, sourceID: band.id)

        let stored = try await repository.sessions(endingFrom: Fixture.at(0), to: Fixture.at(1000))
        #expect(stored == [Sourced(sourceID: band.id, value: session)])
        #expect(stored.first?.value.deepSeconds == TimeInterval(5400))
    }

    @Test func resyncingTheSameNightsDoesNotDuplicateThem() async throws {
        let database = try AppDatabase.inMemory()
        let band = try await Fixture.source(Fixture.band, in: database)
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let repository = SleepRepository(database)
        let window = Fixture.at(-60)...Fixture.at(2000)
        try await repository.save(night(), sourceID: watch.id)

        try await repository.replaceSessions(overlapping: window, sourceID: band.id, with: [night(), night(startMinute: 1440)])
        try await repository.replaceSessions(overlapping: window, sourceID: band.id, with: [night(), night(startMinute: 1440)])

        #expect(try await repository.sessions(endingFrom: Fixture.at(0), to: Fixture.at(5000), sourceID: band.id).count == 2)
        #expect(try await repository.sessions(endingFrom: Fixture.at(0), to: Fixture.at(5000), sourceID: watch.id).count == 1)
        #expect(try await database.rowCount(in: "sleep_stage") == 12)
    }

    @Test func replacingWithNothingRemovesSessionsTheSourceDeleted() async throws {
        let database = try AppDatabase.inMemory()
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SleepRepository(database)
        try await repository.replaceSessions(overlapping: Fixture.at(0)...Fixture.at(500), sourceID: band.id, with: [night()])
        try await repository.replaceSessions(overlapping: Fixture.at(0)...Fixture.at(500), sourceID: band.id, with: [])
        #expect(try await database.rowCount(in: "sleep_session") == 0)
        #expect(try await database.rowCount(in: "sleep_stage") == 0)
    }

    @Test func sessionsOutsideTheWindowAreUntouched() async throws {
        let database = try AppDatabase.inMemory()
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SleepRepository(database)
        let earlier = night(startMinute: -2880)
        try await repository.save(earlier, sourceID: band.id)
        try await repository.replaceSessions(overlapping: Fixture.at(0)...Fixture.at(500), sourceID: band.id, with: [night()])

        let all = try await repository.sessions(endingFrom: Fixture.at(-5000), to: Fixture.at(5000))
        #expect(all.count == 2)
        #expect(all.first?.value == earlier)
    }

    @Test func napFlagAndDeleteWork() async throws {
        let database = try AppDatabase.inMemory()
        let band = try await Fixture.source(Fixture.band, in: database)
        let repository = SleepRepository(database)
        let nap = night(nap: true)
        try await repository.save(nap, sourceID: band.id)
        #expect(try await repository.sessions(endingFrom: Fixture.at(0), to: Fixture.at(1000)).first?.value.isNap == true)
        try await repository.delete(id: nap.id)
        #expect(try await database.rowCount(in: "sleep_stage") == 0)
    }
}
