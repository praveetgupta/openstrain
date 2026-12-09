import CoreModels
import Foundation
import GRDB
import Testing
@testable import Storage

@Suite struct SchemaTests {
    @Test func v1CreatesEveryTable() async throws {
        let database = try AppDatabase.inMemory()
        let expected = [
            "active_energy", "baseline", "body_mass", "cycle", "daily_metrics", "hr_sample", "hrv_sample", "imported_score",
            "journal_entry", "journal_question", "menstrual_flow", "muscle_fatigue", "muscle_stimulus",
            "personal_record", "resp_rate", "resting_hr", "routine", "routine_item", "rr_interval", "settings",
            "sleep_session", "sleep_stage", "source", "spo2", "steps", "sync_cursor", "user_profile", "vo2max",
            "workout", "workout_set", "wrist_temp"
        ]
        #expect(try await database.tableNames() == expected)
    }

    @Test func dataSurvivesReopeningTheFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openstrain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("db.sqlite")
        do {
            let database = try AppDatabase.onDisk(at: url)
            try await ProfileRepository(database).setSetting("units", to: "metric")
        }
        let reopened = try AppDatabase.onDisk(at: url)
        #expect(try await ProfileRepository(reopened).setting("units") == "metric")
    }

    @Test func eraseAllEmptiesEveryTableAndKeepsTheSchema() async throws {
        let database = try AppDatabase.inMemory()
        let source = try await Fixture.source(Fixture.watch, in: database)
        try await SampleRepository(database).insert([HeartRateSample(timestamp: Fixture.at(0), bpm: 60)], sourceID: source.id)
        try await ProfileRepository(database).save(UserProfile(birthYear: 1998))
        let tablesBefore = try await database.tableNames()

        try await database.eraseAll()

        #expect(try await database.tableNames() == tablesBefore)
        for table in tablesBefore {
            #expect(try await database.rowCount(in: table) == 0, "\(table) is not empty")
        }
    }

    @Test func rowCountRejectsUnknownTables() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: StorageError.unknownTable("sqlite_master; DROP")) {
            try await database.rowCount(in: "sqlite_master; DROP")
        }
    }

    @Test func unknownStoredEnumValueIsReportedAsCorrupt() async throws {
        let database = try AppDatabase.inMemory()
        let source = try await Fixture.source(Fixture.watch, in: database)
        try await database.writer.write { db in
            try db.execute(
                sql: "INSERT INTO hr_sample (ts, source_id, bpm, context) VALUES (?, ?, 60, 'levitating')",
                arguments: [Fixture.at(0).timeIntervalSince1970, source.id.uuidString]
            )
        }
        await #expect(throws: StorageError.corruptValue(table: "hr_sample", column: "context")) {
            try await SampleRepository(database).fetch(HeartRateSample.self, from: Fixture.at(-1), to: Fixture.at(1))
        }
    }
}

@Suite struct SourceRepositoryTests {
    @Test func sameOriginResolvesToTheSameSource() async throws {
        let database = try AppDatabase.inMemory()
        let first = try await Fixture.source(Fixture.watch, in: database, profile: "apple_watch", priority: 1)
        let again = try await Fixture.source(Fixture.watch, in: database, profile: "something_else", priority: 9)
        #expect(again == first)
        #expect(try await SourceRepository(database).all() == [first])
    }

    @Test func differentDeviceIsADifferentSource() async throws {
        let database = try AppDatabase.inMemory()
        var otherWatch = Fixture.watch
        otherWatch.productType = "Watch6,1"
        let first = try await Fixture.source(Fixture.watch, in: database)
        let second = try await Fixture.source(otherWatch, in: database)
        #expect(first.id != second.id)
    }

    @Test func profileIsFilledInOnceAndManualAssignmentWins() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SourceRepository(database)
        let unrecognised = try await Fixture.source(Fixture.band, in: database)
        #expect(unrecognised.profileID == nil)

        let matched = try await Fixture.source(Fixture.band, in: database, profile: "whoop_hk")
        #expect(matched.id == unrecognised.id)
        #expect(matched.profileID == "whoop_hk")

        try await repository.setProfile("garmin_cirqa", for: matched.id)
        let afterManual = try await Fixture.source(Fixture.band, in: database, profile: "whoop_hk")
        #expect(afterManual.profileID == "garmin_cirqa")
    }

    @Test func sourcesAreListedByPriority() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SourceRepository(database)
        let watch = try await Fixture.source(Fixture.watch, in: database, priority: 1)
        let band = try await Fixture.source(Fixture.band, in: database, priority: 0)
        #expect(try await repository.all().map(\.id) == [band.id, watch.id])

        try await repository.setPriority(5, for: band.id)
        #expect(try await repository.all().map(\.id) == [watch.id, band.id])
        #expect(try await repository.source(id: band.id)?.priority == 5)
    }

    @Test func deletingASourceRemovesItsData() async throws {
        let database = try AppDatabase.inMemory()
        let watch = try await Fixture.source(Fixture.watch, in: database)
        let band = try await Fixture.source(Fixture.band, in: database)
        let samples = SampleRepository(database)
        try await samples.insert([HeartRateSample(timestamp: Fixture.at(0), bpm: 60)], sourceID: watch.id)
        try await samples.insert([HeartRateSample(timestamp: Fixture.at(0), bpm: 61)], sourceID: band.id)
        let night = SleepSession(start: Fixture.at(0), end: Fixture.at(60), timeZoneID: "UTC", stages: [
            SleepStageInterval(start: Fixture.at(0), end: Fixture.at(60), stage: .light)
        ])
        try await SleepRepository(database).save(night, sourceID: watch.id)

        try await SourceRepository(database).delete(id: watch.id)

        #expect(try await samples.fetch(HeartRateSample.self, from: Fixture.at(-1), to: Fixture.at(1)).map(\.sourceID) == [band.id])
        #expect(try await database.rowCount(in: "sleep_session") == 0)
        #expect(try await database.rowCount(in: "sleep_stage") == 0)
    }
}
