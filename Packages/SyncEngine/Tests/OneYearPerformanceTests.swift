import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing

/// M14-lite: one year of data (365 nights, about 265,000 heart-rate samples) in a database file.
@Suite struct OneYearPerformanceTests {
    @Test func oneYearSeedsRescoresAndReopensWithinBudget() async throws {
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openstrain-year-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("db.sqlite")
        let clock = ContinuousClock()
        let data = SampleDataAdapter(days: 365, endingAt: now, timeZone: .gmt).dataSet
        #expect(data.heartRate.count > 230_000)

        let database = try AppDatabase.onDisk(at: file)
        let seeding = try await clock.measure { try await SampleDataSeeder(database).seed(data, now: now) }
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        var summary: DailyScorer.Summary?
        let rescoring = try await clock.measure { summary = try await scorer.rescore(now: now) }
        #expect(summary?.daysScored == 365)

        // Budgets with room for a busy machine; the measured values are in docs/PROGRESS.md.
        #expect(seeding < .seconds(20), "seeding a year took \(seeding)")
        #expect(rescoring < .seconds(8), "rescoring a year took \(rescoring)")

        let reopening = try await clock.measure {
            let reopened = try AppDatabase.onDisk(at: file)
            _ = try await DailyRepository(reopened).latestSummary()
        }
        #expect(reopening < .seconds(1), "reopening took \(reopening)")

        var bytes = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            bytes += (try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? 0
        }
        #expect(bytes < 80_000_000, "a year takes \(bytes / 1_000_000) MB on disk")
    }
}
