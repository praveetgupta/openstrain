import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing

/// An adapter whose answers the test scripts: batches per type, and types that fail.
private final class ScriptedAdapter: DeviceAdapter, @unchecked Sendable {
    let id = SourceKind.healthkit
    let displayName = "Scripted"
    let capabilities = AdapterCapabilities(
        supported: [.heartRate, .sleep, .workouts],
        supportsBackgroundSync: false,
        supportsHistoricalBackfill: true,
        hrvMetric: nil
    )
    var batches: [DataType: [AdapterBatch]] = [:]
    var failing: Set<DataType> = []
    var backfillFrom: [DataType: Date] = [:]
    var fetchCursors: [DataType: [Data]] = [:]

    func isAvailable() async -> Bool { true }
    func requestAuthorization(for types: Set<DataType>) async throws {}
    func disconnect() async {}

    private func next(_ type: DataType) throws -> AdapterBatch {
        if failing.contains(type) { throw AdapterError.notAuthorized }
        guard var queue = batches[type], !queue.isEmpty else { return AdapterBatch(records: [], cursor: nil) }
        let batch = queue.removeFirst()
        batches[type] = queue
        return batch
    }

    func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch {
        if let cursor { fetchCursors[type, default: []].append(cursor.data) }
        return try next(type)
    }

    func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch {
        backfillFrom[type] = from
        return try next(type)
    }
}

@Suite struct SyncEngineTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
    private static let watch = RecordOrigin(kind: .healthkit, sourceName: "Asha's Apple Watch", productType: "Watch7,5", deviceModel: "Watch")
    private static let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
    private static let scale = RecordOrigin(kind: .healthkit, sourceName: "Some Scale", bundleIdentifier: "com.example.scale")

    private func engine(_ database: AppDatabase, _ adapter: any DeviceAdapter) throws -> SyncEngine {
        SyncEngine(database, adapter: adapter, config: try ScoringConfig.bundled())
    }

    private func heartRate(_ origin: RecordOrigin, minute: Double, bpm: Double) -> NormalizedRecord {
        NormalizedRecord(origin: origin, payload: .heartRate(HeartRateSample(timestamp: Self.now.addingTimeInterval(minute * 60), bpm: bpm)))
    }

    @Test func firstSyncBackfillsStoresAndScoresAndTheSecondAddsNothing() async throws {
        let database = try AppDatabase.inMemory()
        let adapter = SampleDataAdapter(days: 30, endingAt: Self.now, timeZone: Self.zone)
        let sync = try engine(database, adapter)

        let first = try #require(try await sync.sync(now: Self.now, backfillDays: 20))
        #expect(first.wasBackfill)
        #expect(first.failures.isEmpty)
        #expect(first.samplesWritten > 5000)
        #expect((19...22).contains(first.daysScored), "\(first.daysScored) days")
        #expect(try await DailyRepository(database).latestSummary()?.metrics.recovery != nil)
        #expect(try await SourceRepository(database).all().map(\.profileID) == ["sample"])
        let heartRateRows = try await SampleRepository(database).count(HeartRateSample.self)

        let second = try #require(try await sync.sync(now: Self.now))
        #expect(!second.wasBackfill)
        #expect(second.samplesWritten == 0)
        #expect(second.sleepSessions == 0)
        #expect(try await SampleRepository(database).count(HeartRateSample.self) == heartRateRows)
        #expect(try await ProfileRepository(database).setting(SyncEngine.lastSyncSettingKey) == String(Self.now.timeIntervalSince1970))
    }

    @Test func recordsAreStoredUnderTheSourceAndProfileTheyCameFrom() async throws {
        let database = try AppDatabase.inMemory()
        let adapter = ScriptedAdapter()
        adapter.batches[.heartRate] = [AdapterBatch(
            records: [
                heartRate(Self.watch, minute: -3, bpm: 61),
                heartRate(Self.band, minute: -3, bpm: 63),
                heartRate(Self.band, minute: -2, bpm: 64),
                heartRate(Self.scale, minute: -1, bpm: 70)
            ],
            cursor: SyncCursor(data: Data([1]))
        )]
        let report = try #require(try await engine(database, adapter).sync(now: Self.now))
        #expect(report.samplesWritten == 4)

        let sources = try await SourceRepository(database).all()
        let byName = Dictionary(uniqueKeysWithValues: sources.map { ($0.origin.sourceName ?? "", $0) })
        #expect(byName["WHOOP"]?.profileID == "whoop_hk")
        #expect(byName["Asha's Apple Watch"]?.profileID == "apple_watch")
        #expect(byName["Some Scale"]?.profileID == nil)
        // Dedicated wearable before watch before unrecognised sources.
        #expect(sources.map(\.origin.sourceName) == ["WHOOP", "Asha's Apple Watch", "Some Scale"])
        let band = try #require(byName["WHOOP"])
        let stored = try await SampleRepository(database).fetch(HeartRateSample.self, from: .distantPast, to: Self.now, sourceID: band.id)
        #expect(stored.map(\.value.bpm) == [63, 64])
    }

    @Test func aFailingTypeKeepsItsCursorAndTheOthersStillSync() async throws {
        let database = try AppDatabase.inMemory()
        let adapter = ScriptedAdapter()
        adapter.failing = [.sleep]
        adapter.batches[.heartRate] = [AdapterBatch(records: [heartRate(Self.watch, minute: -3, bpm: 61)], cursor: SyncCursor(data: Data([7])))]
        let report = try #require(try await engine(database, adapter).sync(now: Self.now))

        #expect(report.failures.keys.sorted { $0.rawValue < $1.rawValue } == [.sleep])
        #expect(report.samplesWritten == 1)
        let settings = ProfileRepository(database)
        #expect(try await settings.syncCursor(adapter: .healthkit, dataType: .heartRate) == Data([7]))
        #expect(try await settings.syncCursor(adapter: .healthkit, dataType: .sleep) == nil)
    }

    @Test func theSavedCursorIsUsedOnTheNextSyncAndBackfillReachesBackTheGivenDays() async throws {
        let database = try AppDatabase.inMemory()
        let adapter = ScriptedAdapter()
        adapter.batches[.heartRate] = [
            AdapterBatch(records: [heartRate(Self.watch, minute: -3, bpm: 61)], cursor: SyncCursor(data: Data([1]))),
            AdapterBatch(records: [heartRate(Self.watch, minute: -1, bpm: 62)], cursor: SyncCursor(data: Data([2])))
        ]
        let sync = try engine(database, adapter)
        _ = try await sync.sync(now: Self.now, backfillDays: 90)
        #expect(adapter.backfillFrom[.heartRate] == Self.now.addingTimeInterval(-90 * 86_400))
        #expect(adapter.fetchCursors[.heartRate] == nil)

        _ = try await sync.sync(now: Self.now)
        #expect(adapter.fetchCursors[.heartRate] == [Data([1])])
        #expect(try await ProfileRepository(database).syncCursor(adapter: .healthkit, dataType: .heartRate) == Data([2]))
        #expect(try await SampleRepository(database).count(HeartRateSample.self) == 2)
    }

    @Test func nightsAreReplacedAndDeletedWorkoutsRemoved() async throws {
        let database = try AppDatabase.inMemory()
        let adapter = ScriptedAdapter()
        let start = Self.now.addingTimeInterval(-9 * 3600)
        func night(stages: Int) -> NormalizedRecord {
            let length = 8.0 * 3600 / Double(stages)
            let intervals = (0..<stages).map { index in
                let from = start.addingTimeInterval(Double(index) * length)
                return SleepStageInterval(start: from, end: from.addingTimeInterval(length), stage: .light)
            }
            let session = SleepSession(start: start, end: start.addingTimeInterval(8 * 3600), timeZoneID: "UTC", stages: intervals)
            return NormalizedRecord(origin: Self.watch, payload: .sleep(session))
        }
        let run = Workout(start: Self.now.addingTimeInterval(-7200), end: Self.now.addingTimeInterval(-5400), timeZoneID: "UTC", type: .running)
        adapter.batches[.sleep] = [
            AdapterBatch(records: [night(stages: 2)], cursor: SyncCursor(data: Data([1]))),
            AdapterBatch(records: [night(stages: 4)], cursor: SyncCursor(data: Data([2])))
        ]
        adapter.batches[.workouts] = [
            AdapterBatch(records: [NormalizedRecord(origin: Self.watch, externalID: "hk-run", payload: .workout(run))], cursor: SyncCursor(data: Data([1]))),
            AdapterBatch(records: [], deletedExternalIDs: ["hk-run"], cursor: SyncCursor(data: Data([2])))
        ]
        let sync = try engine(database, adapter)

        let first = try #require(try await sync.sync(now: Self.now))
        #expect(first.sleepSessions == 1)
        #expect(first.workouts == 1)
        #expect(try await database.rowCount(in: "workout") == 1)

        let second = try #require(try await sync.sync(now: Self.now))
        #expect(second.workoutsDeleted == 1)
        #expect(try await database.rowCount(in: "workout") == 0)
        #expect(try await database.rowCount(in: "sleep_session") == 1)
        #expect(try await database.rowCount(in: "sleep_stage") == 4)
    }

    @Test func progressNamesEachTypeInOrder() async throws {
        let database = try AppDatabase.inMemory()
        let seen = ProgressLog()
        _ = try await engine(database, ScriptedAdapter()).sync(now: Self.now) { seen.add($0) }
        #expect(seen.values.map(\.dataType) == [.heartRate, .sleep, .workouts])
        #expect(seen.values.map(\.completed) == [0, 1, 2])
        #expect(seen.values.allSatisfy { $0.total == 3 })
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [SyncEngine.Progress] = []

    var values: [SyncEngine.Progress] {
        lock.withLock { stored }
    }

    func add(_ progress: SyncEngine.Progress) {
        lock.withLock { stored.append(progress) }
    }
}
