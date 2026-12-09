import CoreModels
import Foundation

/// Apple Health as a `DeviceAdapter`: anchored queries with persisted anchors, every record
/// tagged with the app and device that wrote it. Which wearable is behind a source is decided
/// later by the device profiles.
public struct HealthKitAdapter: DeviceAdapter {
    /// Types read from Apple Health. Menstrual flow is not read in v1.0.
    public static let readTypes: Set<DataType> = [
        .heartRate, .hrv, .rrIntervals, .restingHR, .respiratoryRate, .spo2, .wristTemperature,
        .vo2max, .steps, .activeEnergy, .sleep, .workouts, .bodyMass
    ]

    public let id = SourceKind.healthkit
    public let displayName = "Apple Health"
    public let capabilities: AdapterCapabilities

    private let store: any HealthStoreProviding
    private let timeZone: @Sendable () -> TimeZone
    private let ownBundleIdentifier: String?

    /// - Parameters:
    ///   - backgroundDelivery: true only with a paid developer account (`PAID_DEV_ACCOUNT`).
    ///   - ownBundleIdentifier: the app's own bundle identifier. Samples this app or its watch
    ///     companion (`<identifier>.watchkitapp`) wrote to Apple Health are skipped when reading,
    ///     so a workout logged here is not imported back as a second workout.
    public init(
        store: any HealthStoreProviding,
        backgroundDelivery: Bool = false,
        ownBundleIdentifier: String? = nil,
        timeZone: @escaping @Sendable () -> TimeZone = { .current }
    ) {
        self.store = store
        self.timeZone = timeZone
        self.ownBundleIdentifier = ownBundleIdentifier
        capabilities = AdapterCapabilities(
            supported: Self.readTypes,
            supportsBackgroundSync: backgroundDelivery,
            supportsHistoricalBackfill: true,
            hrvMetric: nil
        )
    }

    public func isAvailable() async -> Bool {
        store.isHealthDataAvailable()
    }

    public func requestAuthorization(for types: Set<DataType>) async throws {
        guard store.isHealthDataAvailable() else { throw AdapterError.unavailable }
        try await store.requestAuthorization(read: types.intersection(Self.readTypes), writeWorkouts: true)
    }

    /// Everything added since the cursor (an encoded Health anchor). Sleep is special: stage
    /// samples only make sense as whole sessions, so the nights touched by the change are read
    /// again in full and returned as complete sessions.
    public func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch {
        try await fetch(type, since: cursor, from: nil)
    }

    /// First sync: everything from `from` on, and the anchor to continue from afterwards.
    public func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch {
        try await fetch(type, since: nil, from: from)
    }

    public func disconnect() async {}

    /// Starts background delivery for every type the app reads. Returns false, doing nothing,
    /// when this build may not use it (`backgroundDelivery` off) or Health is unavailable.
    @discardableResult
    public func startBackgroundDelivery(onChange: @escaping @Sendable () async -> Void) async throws -> Bool {
        guard capabilities.supportsBackgroundSync, store.isHealthDataAvailable() else { return false }
        try await store.observeChanges(of: Self.readTypes, onChange: onChange)
        return true
    }

    /// True for a sample written by this app or by one of its own targets (the watch companion).
    private func isOwn(_ sample: HealthSample) -> Bool {
        guard let ownBundleIdentifier, let bundle = sample.source.bundleIdentifier else { return false }
        return bundle == ownBundleIdentifier || bundle.hasPrefix(ownBundleIdentifier + ".")
    }

    private func fetch(_ type: DataType, since cursor: SyncCursor?, from: Date?) async throws -> AdapterBatch {
        guard Self.readTypes.contains(type) else { throw AdapterError.unsupported(type) }
        guard store.isHealthDataAvailable() else { throw AdapterError.unavailable }
        var changes = try await store.changes(of: type, since: cursor?.data, from: from)
        changes.added.removeAll(where: isOwn)
        let zone = timeZone()
        var records: [NormalizedRecord]
        if type == .sleep {
            records = []
            if let first = changes.added.map(\.start).min(), let last = changes.added.map(\.end).max() {
                let margin: TimeInterval = 12 * 3600
                let window = try await store.samples(of: .sleep, from: first.addingTimeInterval(-margin), to: last.addingTimeInterval(margin))
                    .filter { !isOwn($0) }
                records = HealthKitNormalizer.sleepRecords(from: window, defaultTimeZone: zone)
            }
        } else {
            records = HealthKitNormalizer.records(from: changes.added, defaultTimeZone: zone)
        }
        return AdapterBatch(records: records, deletedExternalIDs: changes.deletedIDs, cursor: changes.anchor.map(SyncCursor.init(data:)))
    }
}

extension HealthKitAdapter: StrengthWorkoutExporting {
    /// Saves a strength workout logged in this app. Returns nil when Apple Health is unavailable.
    public func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String? {
        guard store.isHealthDataAvailable(), end > start else { return nil }
        return try await store.saveStrengthWorkout(start: start, end: end, kilocalories: kilocalories)
    }
}
