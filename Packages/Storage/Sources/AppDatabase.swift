import CoreModels
import Foundation
import GRDB

/// The app's SQLite database. Create one per process and share it.
///
/// Writes are serialised by GRDB; reads run concurrently (WAL) when the database is on disk.
public final class AppDatabase: Sendable {
    let writer: any DatabaseWriter

    private let migrator: DatabaseMigrator

    /// - Parameters:
    ///   - migrator: the migrations to apply. Tests pass their own to rehearse failures.
    ///   - upTo: stop after this migration. Tests use it to build a database of an older version.
    init(writer: any DatabaseWriter, migrator: DatabaseMigrator = Schema.migrator, upTo last: String? = nil) throws {
        self.writer = writer
        self.migrator = migrator
        // A file written by a newer version of the app has migrations this build does not know.
        // Reading it with an older schema could misread or damage it, so it is left untouched.
        if try writer.read(migrator.hasBeenSuperseded) {
            throw StorageError.databaseIsNewer
        }
        // Each migration runs in its own transaction: a crash or an error part-way leaves the
        // database exactly as it was before that migration, and the next launch tries again.
        if let last {
            try migrator.migrate(writer, upTo: last)
        } else {
            try migrator.migrate(writer)
        }
    }

    /// Opens (creating and migrating if needed) the database file at `url`.
    ///
    /// The containing folder is created with "complete until first unlock" data protection, so
    /// background sync can write while the phone is locked after its first unlock (spec §11).
    public static func onDisk(at url: URL) throws -> AppDatabase {
        let folder = url.deletingLastPathComponent()
        var attributes: [FileAttributeKey: Any] = [:]
        #if os(iOS) || os(watchOS)
        attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        return try AppDatabase(writer: DatabasePool(path: url.path))
    }

    /// A private in-memory database, for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(writer: DatabaseQueue())
    }

    /// Deletes every table and recreates an empty schema ("Delete all data").
    ///
    /// Afterwards the write-ahead log is emptied and the file is rebuilt, so the deleted rows are
    /// gone from the files on disk too, not only unreachable.
    public func eraseAll() async throws {
        try await writer.erase()
        try migrator.migrate(writer)
        let isPool = writer is DatabasePool
        try await writer.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM")
            if isPool {
                try db.checkpoint(.truncate)
            }
        }
    }

    /// Table names in the current schema, for diagnostics and the delete-all test.
    public func tableNames() async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'grdb_%' ORDER BY name")
        }
    }

    /// Number of rows in a table of the current schema.
    public func rowCount(in table: String) async throws -> Int {
        let known = try await tableNames()
        guard known.contains(table) else { throw StorageError.unknownTable(table) }
        return try await writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"\(table)\"") ?? 0
        }
    }
}

public enum StorageError: Error, Equatable, Sendable {
    /// The database file was written by a newer version of the app. It is not opened or changed.
    case databaseIsNewer
    case unknownTable(String)
    /// A stored value could not be turned back into a model, e.g. an unknown enum raw value.
    case corruptValue(table: String, column: String)
}

/// A stored value together with the source it came from.
public struct Sourced<Value: Hashable & Sendable>: Hashable, Sendable {
    public let sourceID: UUID
    public let value: Value

    public init(sourceID: UUID, value: Value) {
        self.sourceID = sourceID
        self.value = value
    }
}

// MARK: - Row helpers shared by the repositories

extension Date {
    var unix: Double { timeIntervalSince1970 }
}

extension Row {
    func date(_ column: String) -> Date {
        Date(timeIntervalSince1970: self[column])
    }

    func optionalDate(_ column: String) -> Date? {
        (self[column] as Double?).map(Date.init(timeIntervalSince1970:))
    }

    func uuid(_ column: String, table: String) throws -> UUID {
        guard let value = UUID(uuidString: self[column]) else {
            throw StorageError.corruptValue(table: table, column: column)
        }
        return value
    }

    func optionalUUID(_ column: String) -> UUID? {
        (self[column] as String?).flatMap(UUID.init(uuidString:))
    }

    func day(_ column: String, table: String) throws -> LocalDay {
        guard let value = LocalDay(self[column] as String) else {
            throw StorageError.corruptValue(table: table, column: column)
        }
        return value
    }

    /// Decodes a stored raw value into its enum.
    func raw<T: RawRepresentable>(_ column: String, table: String) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: self[column]) else {
            throw StorageError.corruptValue(table: table, column: column)
        }
        return value
    }

    func optionalRaw<T: RawRepresentable>(_ column: String) -> T? where T.RawValue == String {
        (self[column] as String?).flatMap(T.init(rawValue:))
    }
}
