import CoreModels
import Foundation
import GRDB

/// Connected sources (`source` table).
public struct SourceRepository: Sendable {
    private let database: AppDatabase
    private static let table = "source"

    public init(_ database: AppDatabase) {
        self.database = database
    }

    /// Returns the stored source for an origin, creating it when it is new.
    ///
    /// An existing source keeps its priority; its profile is updated only when it had none.
    public func resolve(origin: RecordOrigin, profileID: String?, priority: Int, now: Date) async throws -> DataSource {
        try await database.writer.write { db in
            let key = Self.originKey(origin)
            if let row = try Row.fetchOne(db, sql: "SELECT * FROM source WHERE origin_key = ?", arguments: [key]) {
                var existing = try Self.source(row)
                if existing.profileID == nil, let profileID {
                    try db.execute(sql: "UPDATE source SET profile_id = ? WHERE id = ?", arguments: [profileID, existing.id.uuidString])
                    existing.profileID = profileID
                }
                return existing
            }
            let source = DataSource(origin: origin, profileID: profileID, priority: priority, connectedAt: now)
            try db.execute(
                sql: """
                INSERT INTO source (id, origin_key, kind, source_name, bundle_id, product_type, device_name,
                    device_manufacturer, device_model, profile_id, priority, connected_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    source.id.uuidString, key, origin.kind.rawValue, origin.sourceName, origin.bundleIdentifier,
                    origin.productType, origin.deviceName, origin.deviceManufacturer, origin.deviceModel,
                    profileID, priority, now.unix
                ]
            )
            return source
        }
    }

    /// All sources, highest priority (lowest number) first.
    public func all() async throws -> [DataSource] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM source ORDER BY priority, connected_at").map(Self.source)
        }
    }

    public func source(id: UUID) async throws -> DataSource? {
        try await database.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM source WHERE id = ?", arguments: [id.uuidString]).map(Self.source)
        }
    }

    public func setPriority(_ priority: Int, for id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE source SET priority = ? WHERE id = ?", arguments: [priority, id.uuidString])
        }
    }

    /// Assigns a device profile by hand (Settings → Unrecognised sources). Pass nil to clear it.
    public func setProfile(_ profileID: String?, for id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE source SET profile_id = ? WHERE id = ?", arguments: [profileID, id.uuidString])
        }
    }

    /// Removes a source and, through foreign keys, every sample, sleep and workout it provided.
    public func delete(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM source WHERE id = ?", arguments: [id.uuidString])
        }
    }

    /// Identity of an origin: two records with the same key came from the same source.
    static func originKey(_ origin: RecordOrigin) -> String {
        [
            origin.kind.rawValue, origin.bundleIdentifier, origin.sourceName, origin.productType,
            origin.deviceManufacturer, origin.deviceModel, origin.deviceName
        ]
        .map { $0 ?? "" }
        .joined(separator: "\u{1F}")
    }

    private static func source(_ row: Row) throws -> DataSource {
        DataSource(
            id: try row.uuid("id", table: table),
            origin: RecordOrigin(
                kind: try row.raw("kind", table: table),
                sourceName: row["source_name"],
                bundleIdentifier: row["bundle_id"],
                productType: row["product_type"],
                deviceName: row["device_name"],
                deviceManufacturer: row["device_manufacturer"],
                deviceModel: row["device_model"]
            ),
            profileID: row["profile_id"],
            priority: row["priority"],
            connectedAt: row.date("connected_at")
        )
    }
}
