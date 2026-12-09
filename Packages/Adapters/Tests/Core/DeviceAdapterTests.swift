import Adapters
import CoreModels
import Foundation
import Testing

/// A minimal conforming adapter. It proves the protocol can be implemented outside the module
/// and gives the cloud connector stubs a pattern to follow.
private struct SwitchedOffAdapter: DeviceAdapter {
    let id = SourceKind.garmin
    let displayName = "Switched off"
    let capabilities = AdapterCapabilities(
        supported: [.heartRate, .sleep],
        supportsBackgroundSync: false,
        supportsHistoricalBackfill: true,
        hrvMetric: .rmssd
    )

    func isAvailable() async -> Bool { false }
    func requestAuthorization(for types: Set<DataType>) async throws { throw AdapterError.notEnabled }

    func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch {
        guard capabilities.supported.contains(type) else { throw AdapterError.unsupported(type) }
        throw AdapterError.notEnabled
    }

    func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch { throw AdapterError.notEnabled }
    func disconnect() async {}
}

@Suite struct DeviceAdapterTests {
    @Test func switchedOffAdapterThrowsNotEnabled() async {
        let adapter: any DeviceAdapter = SwitchedOffAdapter()
        #expect(await adapter.isAvailable() == false)
        await #expect(throws: AdapterError.notEnabled) {
            try await adapter.fetch(.heartRate, since: nil, until: Date(timeIntervalSince1970: 0))
        }
        await #expect(throws: AdapterError.unsupported(.steps)) {
            try await adapter.fetch(.steps, since: nil, until: Date(timeIntervalSince1970: 0))
        }
    }

    @Test func batchDefaultsToNoDeletions() {
        let batch = AdapterBatch(records: [], cursor: SyncCursor(data: Data([1, 2, 3])))
        #expect(batch.deletedExternalIDs.isEmpty)
        #expect(batch.cursor?.data == Data([1, 2, 3]))
    }

    @Test func cursorRoundTripsThroughJSON() throws {
        let cursor = SyncCursor(data: Data([9, 8, 7]))
        #expect(try JSONDecoder().decode(SyncCursor.self, from: JSONEncoder().encode(cursor)) == cursor)
    }
}
