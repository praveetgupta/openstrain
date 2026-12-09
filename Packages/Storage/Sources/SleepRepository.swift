import CoreModels
import Foundation
import GRDB

/// Sleep sessions and their stage intervals.
public struct SleepRepository: Sendable {
    private let database: AppDatabase
    private static let table = "sleep_session"

    public init(_ database: AppDatabase) {
        self.database = database
    }

    /// Replaces one source's sessions that overlap `range` with `sessions`, in one transaction.
    ///
    /// A re-sync of the same nights is therefore idempotent, and a session the source has
    /// corrected or deleted does not linger.
    public func replaceSessions(overlapping range: ClosedRange<Date>, sourceID: UUID, with sessions: [SleepSession]) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: "DELETE FROM sleep_session WHERE source_id = ? AND start <= ? AND \"end\" >= ?",
                arguments: [sourceID.uuidString, range.upperBound.unix, range.lowerBound.unix]
            )
            for session in sessions {
                try Self.insert(session, sourceID: sourceID, db: db)
            }
        }
    }

    /// Adds or updates one session by its id (manual entry, imports).
    public func save(_ session: SleepSession, sourceID: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM sleep_session WHERE id = ?", arguments: [session.id.uuidString])
            try Self.insert(session, sourceID: sourceID, db: db)
        }
    }

    /// Sessions that end within `from <= end < to`, oldest first, with their stages.
    public func sessions(endingFrom from: Date, to: Date, sourceID: UUID? = nil) async throws -> [Sourced<SleepSession>] {
        try await database.writer.read { db in
            var sql = "SELECT * FROM sleep_session WHERE \"end\" >= ? AND \"end\" < ?"
            var arguments: [(any DatabaseValueConvertible)?] = [from.unix, to.unix]
            if let sourceID {
                sql += " AND source_id = ?"
                arguments.append(sourceID.uuidString)
            }
            sql += " ORDER BY \"end\""
            return try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)).map { row in
                let id = try row.uuid("id", table: Self.table)
                let stages = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM sleep_stage WHERE session_id = ? ORDER BY start, \"end\"",
                    arguments: [id.uuidString]
                ).map { stage in
                    SleepStageInterval(
                        start: stage.date("start"),
                        end: stage.date("end"),
                        stage: try stage.raw("stage", table: "sleep_stage")
                    )
                }
                let session = SleepSession(
                    id: id,
                    start: row.date("start"),
                    end: row.date("end"),
                    timeZoneID: row["tz"],
                    isNap: row["is_nap"],
                    stages: stages
                )
                return Sourced(sourceID: try row.uuid("source_id", table: Self.table), value: session)
            }
        }
    }

    public func delete(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM sleep_session WHERE id = ?", arguments: [id.uuidString])
        }
    }

    private static func insert(_ session: SleepSession, sourceID: UUID, db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO sleep_session (id, source_id, start, "end", tz, is_nap, in_bed_s, asleep_s, awake_s,
                light_s, deep_s, rem_s, latency_s, efficiency)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                session.id.uuidString, sourceID.uuidString, session.start.unix, session.end.unix,
                session.timeZoneID, session.isNap, session.inBedSeconds, session.asleepSeconds,
                session.awakeSeconds, session.lightSeconds, session.deepSeconds, session.remSeconds,
                session.latencySeconds, session.efficiency
            ]
        )
        let statement = try db.cachedStatement(sql: "INSERT INTO sleep_stage (session_id, start, \"end\", stage) VALUES (?, ?, ?, ?)")
        for stage in session.stages {
            try statement.execute(arguments: [session.id.uuidString, stage.start.unix, stage.end.unix, stage.stage.rawValue])
        }
    }
}
