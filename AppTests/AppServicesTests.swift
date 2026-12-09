import CoreModels
import Foundation
import Testing
@testable import OpenStrain

@Suite struct AppServicesTests {
    @Test func inMemoryArgumentGivesAnEmptyTemporaryDatabase() async throws {
        let services = AppServices.make(arguments: ["app", AppServices.inMemoryArgument], databaseURL: nil)
        #expect(services.storageMode == .inMemory)
        #expect(try await services.sources.all().isEmpty)
    }

    @Test func databaseFileIsCreatedAndReusedAcrossLaunches() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("services-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("OpenStrain/openstrain.sqlite")

        let first = AppServices.make(arguments: ["app"], databaseURL: url)
        #expect(first.storageMode == .onDisk)
        try await first.profile.setSetting("units", to: "metric")

        let second = AppServices.make(arguments: ["app"], databaseURL: url)
        #expect(try await second.profile.setting("units") == "metric")
    }

    @Test func unusableDatabaseLocationFallsBackToMemoryAndSaysSo() async throws {
        let services = AppServices.make(arguments: ["app"], databaseURL: nil)
        guard case .inMemoryAfterFailure = services.storageMode else {
            Issue.record("expected the in-memory fallback, got \(services.storageMode)")
            return
        }
        try await services.profile.setSetting("still", to: "works")
        #expect(try await services.profile.setting("still") == "works")
    }

    @Test func manualSourceIsCreatedOnceAndReused() async throws {
        let services = AppServices.inMemory()
        let first = try await services.manualSourceID()
        let second = try await services.manualSourceID()
        #expect(first == second)
        let sources = try await services.sources.all()
        #expect(sources.map(\.kind) == [.manual])
    }

    @Test func defaultDatabaseLivesInApplicationSupport() throws {
        let url = try #require(AppServices.defaultDatabaseURL)
        #expect(url.path.hasSuffix("Application Support/OpenStrain/openstrain.sqlite"))
    }
}

@Suite struct SampleDataLaunchTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func launchArgumentLoadsSampleDataOnce() async throws {
        let services = AppServices.inMemory()
        #expect(await services.hasSampleData() == false)

        await services.runLaunchTasks(arguments: ["app", AppServices.sampleDataArgument])
        let afterFirst = try #require(await StoredDataSummary.load(from: services))
        #expect(afterFirst.isSampleData)
        #expect(afterFirst.nights >= 120)
        #expect(afterFirst.heartRateSamples > 50_000)

        // The launch task also scores the sample history, so Today has something to show.
        let latest = try #require(try await services.daily.latestSummary())
        #expect(latest.metrics.recovery != nil)
        #expect(latest.metrics.dayStrain != nil)

        await services.runLaunchTasks(arguments: ["app", AppServices.sampleDataArgument])
        let afterSecond = try #require(await StoredDataSummary.load(from: services))
        #expect(afterSecond.workouts == afterFirst.workouts)
        #expect(afterSecond.nights == afterFirst.nights)
    }

    @Test func withoutTheArgumentNothingIsLoaded() async throws {
        let services = AppServices.inMemory()
        await services.runLaunchTasks(arguments: ["app"])
        let summary = try #require(await StoredDataSummary.load(from: services))
        #expect(summary == StoredDataSummary(nights: 0, workouts: 0, heartRateSamples: 0, isSampleData: false))
    }

    @Test func seedingAShortHistoryIsFast() async throws {
        let services = AppServices.inMemory()
        let clock = ContinuousClock()
        let elapsed = try await clock.measure {
            try await services.seedSampleData(days: 120, now: now, timeZone: .gmt)
        }
        #expect(elapsed < .seconds(5), "seeding 120 days took \(elapsed)")
    }
}
