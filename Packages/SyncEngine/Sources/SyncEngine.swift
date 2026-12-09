import Adapters
import CoreModels
import Foundation
import Scoring
import Storage

/// Pulls new data from one adapter into the database, then rescores.
///
/// Per data type: read the saved cursor → fetch what is new (or backfill on the first run) →
/// match each record's origin to a stored source and device profile → store → save the new
/// cursor. A type that fails keeps its old cursor and is retried on the next sync; the other
/// types still go through. Every source's data is kept, tagged with its source: which source
/// wins where they overlap is decided when scores are computed, so the user can change the
/// order later without a new sync.
public actor SyncEngine {
    public struct Progress: Hashable, Sendable {
        /// The type being synced now.
        public let dataType: DataType
        public let completed: Int
        public let total: Int
    }

    public struct Report: Hashable, Sendable {
        /// Sample rows written (repeats of stored samples do not count).
        public var samplesWritten = 0
        public var sleepSessions = 0
        public var workouts = 0
        public var workoutsDeleted = 0
        /// Types that failed, with the error text. Their cursors are unchanged.
        public var failures: [DataType: String] = [:]
        public var daysScored = 0
        public var wasBackfill = false

        public init() {}
    }

    /// Settings key with the time of the last finished sync (seconds since 1970).
    public static let lastSyncSettingKey = "last_sync_at"

    private let database: AppDatabase
    private let adapter: any DeviceAdapter
    private let registry: DeviceProfileRegistry
    private let config: ScoringConfig
    private var isSyncing = false

    public init(_ database: AppDatabase, adapter: any DeviceAdapter, config: ScoringConfig, registry: DeviceProfileRegistry = DeviceProfileRegistry()) {
        self.database = database
        self.adapter = adapter
        self.config = config
        self.registry = registry
    }

    /// Runs one sync. A call made while another is running returns nil without doing anything.
    ///
    /// - Parameter backfillDays: how far back the first sync of a data type reaches.
    public func sync(now: Date, backfillDays: Int = 90, progress: (@Sendable (Progress) -> Void)? = nil) async throws -> Report? {
        guard !isSyncing else { return nil }
        isSyncing = true
        defer { isSyncing = false }

        let settings = ProfileRepository(database)
        let types = DataType.allCases.filter(adapter.capabilities.supported.contains)
        var report = Report()
        for (index, type) in types.enumerated() {
            progress?(Progress(dataType: type, completed: index, total: types.count))
            do {
                let saved = try await settings.syncCursor(adapter: adapter.id, dataType: type)
                let batch: AdapterBatch
                if let saved {
                    batch = try await adapter.fetch(type, since: SyncCursor(data: saved), until: now)
                } else {
                    report.wasBackfill = true
                    batch = try await adapter.backfill(type, from: now.addingTimeInterval(-Double(backfillDays) * 86_400), to: now)
                }
                try await store(batch, now: now, into: &report)
                if let cursor = batch.cursor {
                    try await settings.setSyncCursor(cursor.data, adapter: adapter.id, dataType: type)
                }
            } catch {
                report.failures[type] = String(describing: error)
                AppIdentity.logger("sync").error("sync of \(type.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
        report.daysScored = try await DailyScorer(database, config: config, registry: registry).rescore(now: now).daysScored
        try await settings.setSetting(Self.lastSyncSettingKey, to: String(now.timeIntervalSince1970))
        let written = report.samplesWritten
        let failed = report.failures.count
        AppIdentity.logger("sync").info("sync done: \(written, privacy: .public) samples, \(failed, privacy: .public) failed types")
        return report
    }

    /// Stores records that did not come through a cursor (a file import), then rescores.
    public func ingest(_ records: [NormalizedRecord], now: Date) async throws -> Report {
        var report = Report()
        try await store(AdapterBatch(records: records, cursor: nil), now: now, into: &report)
        report.daysScored = try await DailyScorer(database, config: config, registry: registry).rescore(now: now).daysScored
        return report
    }

    // MARK: Storing

    private func store(_ batch: AdapterBatch, now: Date, into report: inout Report) async throws {
        let sources = SourceRepository(database)
        let samples = SampleRepository(database)
        let workouts = WorkoutRepository(database)

        for (origin, records) in Dictionary(grouping: batch.records, by: \.origin) {
            let profile = registry.match(HKSourceInfo(origin))
            let source = try await sources.resolve(origin: origin, profileID: profile?.id, priority: profile?.defaultPriority ?? 5, now: now)
            if profile == nil {
                // Names only, no values: device reports use this to tighten the matchers.
                AppIdentity.logger("sync").notice("unrecognised source kind \(origin.kind.rawValue, privacy: .public)")
            }
            var buckets = Buckets()
            for record in records {
                buckets.add(record)
            }
            report.samplesWritten += try await samples.insert(buckets.heartRate, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.hrv, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.beats, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.restingHR, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.respiratoryRate, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.spo2, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.temperature, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.vo2max, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.steps, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.energy, sourceID: source.id)
            report.samplesWritten += try await samples.insert(buckets.bodyMass, sourceID: source.id)

            if let first = buckets.sleep.map(\.start).min(), let last = buckets.sleep.map(\.end).max() {
                // The adapter delivers whole sessions for the nights it touched: replace those nights.
                try await SleepRepository(database).replaceSessions(overlapping: first...last, sourceID: source.id, with: buckets.sleep)
                report.sleepSessions += buckets.sleep.count
            }
            for (workout, externalID) in buckets.workouts {
                try await workouts.save(workout, sourceID: source.id, externalID: externalID)
                report.workouts += 1
            }
        }

        if !batch.deletedExternalIDs.isEmpty {
            for source in try await sources.all() where source.kind == adapter.id {
                report.workoutsDeleted += try await workouts.deleteWorkouts(externalIDs: batch.deletedExternalIDs, sourceID: source.id)
            }
        }
    }

    /// Records of one source, sorted into arrays per table.
    private struct Buckets {
        var heartRate: [HeartRateSample] = []
        var hrv: [HRVSample] = []
        var beats: [RRInterval] = []
        var restingHR: [RestingHeartRate] = []
        var respiratoryRate: [RespiratoryRateSample] = []
        var spo2: [SpO2Sample] = []
        var temperature: [WristTemperatureSample] = []
        var vo2max: [VO2MaxSample] = []
        var steps: [StepCountSample] = []
        var energy: [ActiveEnergySample] = []
        var bodyMass: [BodyMassSample] = []
        var sleep: [SleepSession] = []
        var workouts: [(Workout, String?)] = []

        mutating func add(_ record: NormalizedRecord) {
            switch record.payload {
            case .heartRate(let value): heartRate.append(value)
            case .hrv(let value): hrv.append(value)
            case .rrIntervals(let values): beats.append(contentsOf: values)
            case .restingHR(let value): restingHR.append(value)
            case .respiratoryRate(let value): respiratoryRate.append(value)
            case .spo2(let value): spo2.append(value)
            case .wristTemperature(let value): temperature.append(value)
            case .vo2max(let value): vo2max.append(value)
            case .steps(let value): steps.append(value)
            case .activeEnergy(let value): energy.append(value)
            case .bodyMass(let value): bodyMass.append(value)
            case .sleep(let value): sleep.append(value)
            case .workout(let value): workouts.append((value, record.externalID))
            case .menstrualFlow: break
            }
        }
    }
}
