import CoreModels
import Foundation
import GRDB

/// Journal questions and the answers given per cycle.
public struct JournalRepository: Sendable {
    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    /// Adds or updates a question by id.
    public func save(_ question: JournalQuestion) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO journal_question (id, text, kind) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET text = excluded.text, kind = excluded.kind
                """,
                arguments: [question.id.uuidString, question.text, question.kind.rawValue]
            )
        }
    }

    /// All questions in the order they were created.
    public func questions() async throws -> [JournalQuestion] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM journal_question ORDER BY rowid").map { row in
                JournalQuestion(
                    id: try row.uuid("id", table: "journal_question"),
                    text: row["text"],
                    kind: try row.raw("kind", table: "journal_question")
                )
            }
        }
    }

    /// Deletes a question and every answer to it.
    public func deleteQuestion(id: UUID) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM journal_question WHERE id = ?", arguments: [id.uuidString])
        }
    }

    /// Adds or replaces answers, one per (cycle, question).
    public func save(_ entries: [JournalEntry]) async throws {
        guard !entries.isEmpty else { return }
        try await database.writer.write { db in
            for entry in entries {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO journal_entry (cycle_id, question_id, value) VALUES (?, ?, ?)",
                    arguments: [entry.cycleID.uuidString, entry.questionID.uuidString, entry.value]
                )
            }
        }
    }

    public func entries(cycleID: UUID) async throws -> [JournalEntry] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM journal_entry WHERE cycle_id = ?", arguments: [cycleID.uuidString])
                .map(Self.entry)
        }
    }

    /// Every answer to one question, for the impact analysis.
    public func entries(questionID: UUID) async throws -> [JournalEntry] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM journal_entry WHERE question_id = ?", arguments: [questionID.uuidString])
                .map(Self.entry)
        }
    }

    private static func entry(_ row: Row) throws -> JournalEntry {
        JournalEntry(
            cycleID: try row.uuid("cycle_id", table: "journal_entry"),
            questionID: try row.uuid("question_id", table: "journal_entry"),
            value: row["value"]
        )
    }
}
