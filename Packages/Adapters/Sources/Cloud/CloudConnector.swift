import CoreModels
import Foundation

/// A cloud connector that is built but switched off: it has an identity, says what it would
/// deliver, and refuses every call with `AdapterError.notEnabled`. No connector makes a network
/// call in v1.0. Each has a pure mapping layer (see the `…Mapper` types) and a page in
/// `docs/adapters/`.
public protocol DisabledCloudConnector: DeviceAdapter {
    /// The flag that would switch the connector on. Always off in v1.0.
    var featureFlag: FeatureFlag { get }
}

extension DisabledCloudConnector {
    public func isAvailable() async -> Bool { false }

    public func requestAuthorization(for types: Set<DataType>) async throws {
        throw AdapterError.notEnabled
    }

    public func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch {
        throw AdapterError.notEnabled
    }

    public func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch {
        throw AdapterError.notEnabled
    }

    public func disconnect() async {}
}

/// Google Health API (successor of the Fitbit Web API). Needs Google's app verification and a
/// CASA security assessment: `docs/adapters/google_health.md`.
public struct GoogleHealthConnector: DisabledCloudConnector {
    public let id = SourceKind.googleHealth
    public let displayName = "Google Health"
    public let featureFlag = FeatureFlag.googleHealthAPI
    public let capabilities = AdapterCapabilities(
        supported: [.heartRate, .hrv, .restingHR, .respiratoryRate, .spo2, .steps, .sleep, .workouts],
        supportsBackgroundSync: false, supportsHistoricalBackfill: true, hrvMetric: .rmssd
    )

    public init() {}
}

/// Garmin Connect Developer Program (Health API). The only route to Garmin's HRV, stress and
/// full sleep: `docs/adapters/garmin_connect.md`.
public struct GarminConnectConnector: DisabledCloudConnector {
    public let id = SourceKind.garmin
    public let displayName = "Garmin Connect"
    public let featureFlag = FeatureFlag.garminAPI
    public let capabilities = AdapterCapabilities(
        supported: [.heartRate, .hrv, .restingHR, .respiratoryRate, .spo2, .steps, .activeEnergy, .sleep, .workouts],
        supportsBackgroundSync: false, supportsHistoricalBackfill: true, hrvMetric: .rmssd
    )

    public init() {}
}

/// Zepp partner platform (Amazfit). Needs enterprise verification: `docs/adapters/zepp.md`.
public struct ZeppConnector: DisabledCloudConnector {
    public let id = SourceKind.zepp
    public let displayName = "Zepp"
    public let featureFlag = FeatureFlag.zeppAPI
    public let capabilities = AdapterCapabilities(
        supported: [.heartRate, .hrv, .restingHR, .steps, .sleep, .workouts],
        supportsBackgroundSync: false, supportsHistoricalBackfill: true, hrvMetric: .rmssd
    )

    public init() {}
}

/// One interface for paid aggregators (Terra, Spike, Sahha and similar). Needs a backend:
/// `docs/adapters/aggregator.md`.
public struct AggregatorConnector: DisabledCloudConnector {
    public let id = SourceKind.aggregator
    public let displayName = "Aggregator"
    public let featureFlag = FeatureFlag.aggregator
    public let capabilities = AdapterCapabilities(
        supported: [.heartRate, .hrv, .restingHR, .respiratoryRate, .spo2, .steps, .sleep, .workouts],
        supportsBackgroundSync: false, supportsHistoricalBackfill: true, hrvMetric: .rmssd
    )

    public init() {}
}

/// Every cloud connector, all disabled.
public enum CloudConnectors {
    public static let all: [any DisabledCloudConnector] = [
        GoogleHealthConnector(), GarminConnectConnector(), ZeppConnector(), AggregatorConnector()
    ]
}
