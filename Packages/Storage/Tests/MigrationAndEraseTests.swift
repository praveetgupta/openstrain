import CoreModels
import Foundation
import GRDB
import Testing
@testable import Storage

@Suite struct MigrationSafetyTests {
    private func temporaryFile() -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openstrain-\(UUID().uuidString)")
        return (folder, folder.appendingPathComponent("db.sqlite"))
    }

    private func open(_ url: URL, migrator: DatabaseMigrator = Schema.migrator, upTo last: String? = nil) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try AppDatabase(writer: DatabasePool(path: url.path), migrator: migrator, upTo: last)
    }

    @Test func aVersionOneDatabaseIsUpgradedWithItsDataIntact() async throws {
        let (folder, file) = temporaryFile()
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let old = try open(file, upTo: "v1")
            #expect(try await old.tableNames().contains("imported_score") == false)
            let source = try await Fixture.source(Fixture.watch, in: old)
            try await SampleRepository(old).insert([HeartRateSample(timestamp: Fixture.at(0), bpm: 61)], sourceID: source.id)
            try await ProfileRepository(old).save(UserProfile(birthYear: 1998))
        }
        let current = try AppDatabase.onDisk(at: file)
        #expect(try await current.tableNames().contains("imported_score"))
        #expect(try await SampleRepository(current).count(HeartRateSample.self) == 1)
        #expect(try await ProfileRepository(current).profile()?.birthYear == 1998)
        try await DailyRepository(current).save([ImportedDayScore(day: Fixture.day, source: .whoopExport, recovery: 60)])
        #expect(try await current.rowCount(in: "imported_score") == 1)
    }

    @Test func aMigrationThatFailsPartWayLeavesTheDatabaseAsItWas() async throws {
        let (folder, file) = temporaryFile()
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let database = try AppDatabase.onDisk(at: file)
            try await ProfileRepository(database).setSetting("units", to: "metric")
        }
        struct Interrupted: Error {}
        var broken = Schema.migrator
        broken.registerMigration("v999-interrupted") { db in
            try db.execute(sql: "CREATE TABLE half_done (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "DELETE FROM settings")
            throw Interrupted()
        }
        #expect(throws: Interrupted.self) { _ = try open(file, migrator: broken) }

        let reopened = try AppDatabase.onDisk(at: file)
        #expect(try await reopened.tableNames().contains("half_done") == false)
        #expect(try await ProfileRepository(reopened).setting("units") == "metric")
    }

    @Test func aDatabaseFromANewerAppVersionIsRefusedAndLeftUntouched() async throws {
        let (folder, file) = temporaryFile()
        defer { try? FileManager.default.removeItem(at: folder) }
        var newer = Schema.migrator
        newer.registerMigration("v999-from-the-future") { db in
            try db.execute(sql: "CREATE TABLE future_table (id INTEGER PRIMARY KEY)")
        }
        do {
            let database = try open(file, migrator: newer)
            try await ProfileRepository(database).setSetting("units", to: "metric")
        }
        #expect(throws: StorageError.databaseIsNewer) { _ = try AppDatabase.onDisk(at: file) }

        let stillThere = try open(file, migrator: newer)
        #expect(try await stillThere.tableNames().contains("future_table"))
        #expect(try await ProfileRepository(stillThere).setting("units") == "metric")
    }

    @Test func everyRegisteredMigrationIsAppliedOnAFreshDatabase() throws {
        let database = try AppDatabase.inMemory()
        let applied = try database.writer.read { db in try Schema.migrator.appliedIdentifiers(db) }
        #expect(applied == Set(Schema.migrator.migrations))
        #expect(Schema.migrator.migrations.first == "v1")
    }
}

@Suite struct EraseOnDiskTests {
    /// "Delete all data" must remove the data from the files, not only from the tables.
    @Test func erasedDataIsGoneFromTheDatabaseFilesOnDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openstrain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("db.sqlite")
        let marker = "MARKER-7f3a9c-DEVICE-NAME"
        let database = try AppDatabase.onDisk(at: file)
        let origin = RecordOrigin(kind: .healthkit, sourceName: marker, productType: "Watch7,5")
        let source = try await SourceRepository(database).resolve(origin: origin, profileID: nil, priority: 1, now: Fixture.at(0))
        let samples = (0..<5000).map { HeartRateSample(timestamp: Fixture.at(Double($0)), bpm: 60) }
        try await SampleRepository(database).insert(samples, sourceID: source.id)

        func bytesOnDisk() throws -> (containsMarker: Bool, size: Int) {
            var found = false
            var size = 0
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                let data = try Data(contentsOf: folder.appendingPathComponent(name))
                size += data.count
                if data.range(of: Data(marker.utf8)) != nil { found = true }
            }
            return (found, size)
        }
        let before = try bytesOnDisk()
        #expect(before.containsMarker)

        try await database.eraseAll()

        let after = try bytesOnDisk()
        #expect(!after.containsMarker)
        #expect(after.size < before.size)
        #expect(try await database.rowCount(in: "hr_sample") == 0)
        // The database is still usable afterwards.
        _ = try await Fixture.source(Fixture.watch, in: database)
        #expect(try await database.rowCount(in: "source") == 1)
    }
}
