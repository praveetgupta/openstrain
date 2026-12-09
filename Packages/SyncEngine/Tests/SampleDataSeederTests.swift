import Adapters
import CoreModels
import Foundation
import Storage
import SyncEngine
import Testing

@Suite struct SampleDataSeederTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let data = SampleDataAdapter(days: 14, endingAt: now, timeZone: TimeZone(identifier: "Asia/Kolkata") ?? .gmt).dataSet

    @Test func seedingStoresEveryRecordUnderOneSampleSource() async throws {
        let database = try AppDatabase.inMemory()
        let summary = try await SampleDataSeeder(database).seed(Self.data, now: Self.now)

        let sources = try await SourceRepository(database).all()
        #expect(sources.map(\.kind) == [.sample])
        #expect(sources.first?.id == summary.sourceID)
        #expect(try await SampleRepository(database).count(HeartRateSample.self) == Self.data.heartRate.count)
        #expect(try await SampleRepository(database).count(HRVSample.self) == Self.data.hrv.count)
        #expect(try await database.rowCount(in: "sleep_session") == Self.data.sleep.count)
        #expect(try await database.rowCount(in: "workout") == Self.data.workouts.count)
        #expect(summary.sleepSessions == Self.data.sleep.count)
        #expect(try await ProfileRepository(database).setting(SampleDataSeeder.settingKey) == "1")
    }

    @Test func storedNightsEqualTheGeneratedOnes() async throws {
        let database = try AppDatabase.inMemory()
        try await SampleDataSeeder(database).seed(Self.data, now: Self.now)
        let stored = try await SleepRepository(database).sessions(endingFrom: .distantPast, to: Self.now.addingTimeInterval(1))
        #expect(stored.map(\.value) == Self.data.sleep)
    }

    @Test func seedingTwiceAddsNothing() async throws {
        let database = try AppDatabase.inMemory()
        let seeder = SampleDataSeeder(database)
        let first = try await seeder.seed(Self.data, now: Self.now)
        let second = try await seeder.seed(Self.data, now: Self.now)

        #expect(first.samplesWritten > 5000)
        // Day-keyed samples (resting heart rate, wrist temperature) are rewritten; nothing else is.
        #expect(second.samplesWritten == Self.data.restingHeartRate.count + Self.data.wristTemperature.count)
        #expect(try await SampleRepository(database).count(HeartRateSample.self) == Self.data.heartRate.count)
        #expect(try await database.rowCount(in: "sleep_session") == Self.data.sleep.count)
        #expect(try await database.rowCount(in: "workout") == Self.data.workouts.count)
        #expect(try await database.rowCount(in: "source") == 1)
    }
}
