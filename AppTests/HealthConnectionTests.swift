import Adapters
import CoreModels
import Foundation
import Storage
import SyncEngine
import Testing
@testable import OpenStrain

/// Apple Health with a handful of heart-rate samples and one night of sleep from a watch.
private final class FakeHealth: HealthStoreProviding, @unchecked Sendable {
    static let now = Date(timeIntervalSince1970: 1_796_644_800)
    static let watch = HKSourceInfo(sourceName: "Asha's Apple Watch", productType: "Watch7,5", deviceModel: "Watch")

    var available = true
    var authorizationRequests = 0
    var samples: [HealthSample] = {
        let wake = now.addingTimeInterval(-6 * 3600)
        var all: [HealthSample] = (0..<480).map { minute in
            let start = wake.addingTimeInterval(Double(minute - 480) * 60)
            return HealthSample(id: "hr-\(minute)", dataType: .heartRate, start: start, end: wake, source: watch, value: 55)
        }
        all.append(HealthSample(id: "s1", dataType: .sleep, start: wake.addingTimeInterval(-8 * 3600), end: wake, source: watch, sleepStage: .light))
        return all
    }()

    func isHealthDataAvailable() -> Bool { available }

    func requestAuthorization(read types: Set<DataType>, writeWorkouts: Bool) async throws {
        authorizationRequests += 1
    }

    func changes(of type: DataType, since anchor: Data?, from: Date?) async throws -> HealthChanges {
        let added = anchor == nil ? samples.filter { $0.dataType == type } : []
        return HealthChanges(added: added, anchor: Data([1]))
    }

    func samples(of type: DataType, from: Date, to: Date) async throws -> [HealthSample] {
        samples.filter { $0.dataType == type && $0.end > from && $0.start < to }
    }

    func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String { "saved" }

    var observed: Set<DataType> = []
    var deliver: (@Sendable () async -> Void)?

    func observeChanges(of types: Set<DataType>, onChange: @escaping @Sendable () async -> Void) async throws {
        observed = types
        deliver = onChange
    }
}

@Suite struct HealthConnectionTests {
    private func services(_ store: FakeHealth?, paid: Bool = false) -> AppServices {
        let adapter = store.map { HealthKitAdapter(store: $0, backgroundDelivery: paid, timeZone: { .gmt }) }
        do {
            return AppServices(database: try AppDatabase.inMemory(), storageMode: .inMemory, healthAdapter: adapter)
        } catch {
            fatalError("in-memory database failed: \(error)")
        }
    }

    @Test func aBuildWithoutHealthKitOffersNothingAndConnectingFails() async throws {
        let services = services(nil)
        #expect(await services.isHealthAvailable() == false)
        #expect(try await services.syncHealth() == nil)
        await #expect(throws: AppServices.HealthError.unavailable) {
            try await services.connectAppleHealth()
        }
        let later = FakeHealth.now.addingTimeInterval(60)
        #expect(try await services.healthExporter.saveStrengthWorkout(start: FakeHealth.now, end: later, kilocalories: nil) == nil)
    }

    @Test func aDeviceWithoutHealthDataIsUnavailable() async throws {
        let store = FakeHealth()
        store.available = false
        let services = services(store)
        #expect(await services.isHealthAvailable() == false)
        await #expect(throws: AppServices.HealthError.unavailable) {
            try await services.connectAppleHealth()
        }
        #expect(store.authorizationRequests == 0)
    }

    @Test func nothingSyncsBeforeTheUserConnects() async throws {
        let store = FakeHealth()
        let services = services(store)
        #expect(await services.isHealthAvailable())
        #expect(await services.isHealthConnected() == false)
        #expect(try await services.syncHealth(now: FakeHealth.now) == nil)
        await services.syncOnForeground(now: FakeHealth.now)
        #expect(try await services.samples.count(HeartRateSample.self) == 0)
        #expect(store.authorizationRequests == 0)
    }

    @Test func connectingAsksOnceBackfillsAndScores() async throws {
        let store = FakeHealth()
        let services = services(store)
        let report = try #require(try await services.connectAppleHealth(now: FakeHealth.now))

        #expect(store.authorizationRequests == 1)
        #expect(report.wasBackfill)
        #expect(report.samplesWritten == 480)
        #expect(report.sleepSessions == 1)
        #expect(report.daysScored == 1)
        #expect(await services.isHealthConnected())
        #expect(await services.lastSync() == FakeHealth.now)
        let sources = try await services.sources.all()
        #expect(sources.map(\.profileID) == ["apple_watch"])
        #expect(try await services.daily.latestSummary()?.metrics.restingHeartRate == 55)

        // The exporter is the same adapter, so Save to Apple Health now reaches the store.
        let saved = try await services.healthExporter.saveStrengthWorkout(start: FakeHealth.now, end: FakeHealth.now.addingTimeInterval(60), kilocalories: 10)
        #expect(saved == "saved")
    }

    @Test func foregroundSyncIsThrottledToFiveMinutes() async throws {
        let store = FakeHealth()
        let services = services(store)
        try await services.connectAppleHealth(now: FakeHealth.now)

        await services.syncOnForeground(now: FakeHealth.now.addingTimeInterval(120))
        #expect(await services.lastSync() == FakeHealth.now)
        await services.syncOnForeground(now: FakeHealth.now.addingTimeInterval(400))
        #expect(await services.lastSync() == FakeHealth.now.addingTimeInterval(400))
    }

    @Test func theSyncSummaryNamesWhatFailed() {
        var report = SyncEngine.Report()
        report.samplesWritten = 1240
        report.sleepSessions = 3
        report.daysScored = 90
        #expect(HealthConnectionSection.summary(of: report) == "1240 new samples, 3 sleep sessions. 90 days scored.")
        report.failures = [.sleep: "x", .hrv: "y"]
        #expect(HealthConnectionSection.summary(of: report).hasSuffix("Could not read: hrv, sleep. It will be tried again next time."))
    }

    @Test func aFreeBuildNeverAsksForBackgroundDelivery() async throws {
        let store = FakeHealth()
        let services = services(store)
        try await services.connectAppleHealth(now: FakeHealth.now)
        #expect(await services.startBackgroundHealthSync() == false)
        #expect(store.observed.isEmpty)
    }

    @Test func aPaidBuildObservesEveryReadTypeAfterConnectingAndSyncsOnDelivery() async throws {
        let store = FakeHealth()
        let services = services(store, paid: true)
        #expect(await services.startBackgroundHealthSync() == false, "nothing is observed before the user connects")
        #expect(store.observed.isEmpty)

        try await services.connectAppleHealth(now: FakeHealth.now)
        #expect(store.observed == HealthKitAdapter.readTypes)
        let first = try #require(await services.lastSync())

        // Apple Health reports new data: the app syncs without being opened.
        let deliver = try #require(store.deliver)
        await deliver()
        let second = try #require(await services.lastSync())
        #expect(second > first)
    }
}
