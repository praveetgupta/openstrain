import CoreModels
import Foundation
import Storage

/// What the Journal screen reads and writes.
protocol JournalStore: Sendable {
    func questions() async throws -> [JournalQuestion]
    func save(_ question: JournalQuestion) async throws
    func deleteQuestion(id: UUID) async throws
    /// The cycle of a wake day, created if the day has none yet (no sleep data, manual use).
    func cycle(for day: LocalDay, now: Date, timeZone: TimeZone) async throws -> Cycle
    func entries(cycleID: UUID) async throws -> [JournalEntry]
    func entries(questionID: UUID) async throws -> [JournalEntry]
    func save(_ entries: [JournalEntry]) async throws
    /// Recovery percentage per cycle id for wake days in the range, where a score exists.
    func recoveryByCycle(from: LocalDay, to: LocalDay) async throws -> [UUID: Int]
}

struct LiveJournalStore: JournalStore {
    private let journal: JournalRepository
    private let daily: DailyRepository

    init(database: AppDatabase) {
        journal = JournalRepository(database)
        daily = DailyRepository(database)
    }

    func questions() async throws -> [JournalQuestion] {
        try await journal.questions()
    }

    func save(_ question: JournalQuestion) async throws {
        try await journal.save(question)
    }

    func deleteQuestion(id: UUID) async throws {
        try await journal.deleteQuestion(id: id)
    }

    func cycle(for day: LocalDay, now: Date, timeZone: TimeZone) async throws -> Cycle {
        if let existing = try await daily.cycle(wakeDay: day) { return existing }
        let start = day.start(in: timeZone) ?? now
        return try await daily.save(Cycle(start: start, wakeDay: day, timeZoneID: timeZone.identifier))
    }

    func entries(cycleID: UUID) async throws -> [JournalEntry] {
        try await journal.entries(cycleID: cycleID)
    }

    func entries(questionID: UUID) async throws -> [JournalEntry] {
        try await journal.entries(questionID: questionID)
    }

    func save(_ entries: [JournalEntry]) async throws {
        try await journal.save(entries)
    }

    func recoveryByCycle(from: LocalDay, to: LocalDay) async throws -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for summary in try await daily.summaries(from: from, to: to) {
            if let recovery = summary.metrics.recovery { result[summary.cycle.id] = recovery }
        }
        return result
    }
}
