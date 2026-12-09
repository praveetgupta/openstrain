import CoreModels
import Foundation
import Scoring
import Storage
import Testing
@testable import OpenStrain

@Suite struct DeleteAllTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func deletingEverythingLeavesNoRowNoScoreAndNoExportBehind() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 20, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        let latest = try #require(try await services.daily.latestSummary())
        try await services.journal.save(JournalDefaults.readiness)
        try await services.journal.save([JournalEntry(cycleID: latest.cycle.id, questionID: JournalDefaults.readiness.id, value: 4)])
        try await services.profile.save(UserProfile(birthYear: 1998))
        try await services.profile.setSetting(AppServices.healthConnectedKey, to: "1")
        try await services.daily.save([ImportedDayScore(day: latest.cycle.wakeDay, source: .whoopExport, recovery: 64)])
        _ = try await services.manualSourceID()
        let export = try await DataExporter(services: services).export(now: now, timeZone: .gmt)
        #expect(FileManager.default.fileExists(atPath: export.folder.path))
        #expect(try await services.dayScores(now: now).count == 20)

        try await services.deleteAllData()

        for table in try await services.database.tableNames() {
            #expect(try await services.database.rowCount(in: table) == 0, "\(table) still has rows")
        }
        #expect(try await services.dayScores(now: now).isEmpty)
        #expect(try await TodaySnapshot.load(from: services, config: try ScoringConfig.bundled()) == nil)
        #expect(await services.hasSampleData() == false)
        #expect(await services.isHealthConnected() == false)
        #expect(await services.lastSync() == nil)
        #expect(try await services.profile.profile() == nil)
        #expect(!FileManager.default.fileExists(atPath: export.folder.path))
        #expect(!FileManager.default.fileExists(atPath: DataExporter.workingDirectory.path))
    }

    @Test func theAppWorksAgainAfterADelete() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 10, now: now, timeZone: .gmt)
        try await services.deleteAllData()

        try await services.seedSampleData(days: 10, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        #expect(try await services.daily.latestSummary()?.metrics.recovery != nil)
        let manual = try await services.manualSourceID()
        #expect(try await services.sources.source(id: manual) != nil)
    }
}
