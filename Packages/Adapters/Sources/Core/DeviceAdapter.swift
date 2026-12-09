import CoreModels
import Foundation

/// What an adapter can deliver.
public struct AdapterCapabilities: Hashable, Sendable {
    public let supported: Set<DataType>
    public let supportsBackgroundSync: Bool
    public let supportsHistoricalBackfill: Bool
    /// `.sdnn` for Apple Watch, `.rmssd` for WHOOP, Oura, Polar and Garmin. Nil when the adapter
    /// delivers no HRV, or when it depends on the device behind it (Apple Health).
    public let hrvMetric: HRVMetric?

    public init(
        supported: Set<DataType>,
        supportsBackgroundSync: Bool,
        supportsHistoricalBackfill: Bool,
        hrvMetric: HRVMetric?
    ) {
        self.supported = supported
        self.supportsBackgroundSync = supportsBackgroundSync
        self.supportsHistoricalBackfill = supportsHistoricalBackfill
        self.hrvMetric = hrvMetric
    }
}

/// Opaque resume point for one data type of one adapter. For Apple Health it wraps an encoded
/// `HKQueryAnchor`. Stored in the `sync_cursor` table.
public struct SyncCursor: Codable, Hashable, Sendable {
    public var data: Data

    public init(data: Data) {
        self.data = data
    }
}

/// Records from one fetch, plus where to resume next time.
public struct AdapterBatch: Hashable, Sendable {
    public let records: [NormalizedRecord]
    /// External identifiers of records the source has deleted since the last cursor.
    public let deletedExternalIDs: [String]
    /// Nil when the adapter has no incremental cursor (imports, sample data).
    public let cursor: SyncCursor?

    public init(records: [NormalizedRecord], deletedExternalIDs: [String] = [], cursor: SyncCursor?) {
        self.records = records
        self.deletedExternalIDs = deletedExternalIDs
        self.cursor = cursor
    }
}

public enum AdapterError: Error, Equatable, Sendable {
    /// The connector is switched off by its feature flag (all cloud connectors in v1.0).
    case notEnabled
    /// The data source does not exist on this device (for example Apple Health on an iPad).
    case unavailable
    /// The adapter does not deliver this data type.
    case unsupported(DataType)
    case notAuthorized
}

/// One way data gets into the app: Apple Health, manual entry, an import, sample data, or a cloud
/// connector. Adapters only read and normalise; de-duplication and storage belong to the sync engine.
public protocol DeviceAdapter: Sendable {
    var id: SourceKind { get }
    var displayName: String { get }
    var capabilities: AdapterCapabilities { get }
    func isAvailable() async -> Bool
    func requestAuthorization(for types: Set<DataType>) async throws
    /// Incremental fetch since the stored cursor. Returns normalised records and the new cursor.
    func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch
    func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch
    func disconnect() async
}
