import CoreModels
import Foundation
import Observation

/// The questions every journal starts with. The two check-in questions have fixed ids, so the
/// data export can find them (`readiness_1_5`, `soreness_1_5`).
enum JournalDefaults {
    static let readiness = JournalQuestion(
        id: UUID(uuidString: "0A000000-0000-4000-8000-000000000001") ?? UUID(),
        text: "How ready do you feel?", kind: .scale
    )
    static let soreness = JournalQuestion(
        id: UUID(uuidString: "0A000000-0000-4000-8000-000000000002") ?? UUID(),
        text: "How sore are you?", kind: .scale
    )
    static let behaviours = ["Alcohol", "Caffeine after 2 pm", "Late meal", "Screens in bed", "Stressful day"]

    static var checkInIDs: Set<UUID> { [readiness.id, soreness.id] }
}

/// The morning check-in (readiness and soreness, 1 to 5), yesterday's yes/no behaviours, and the
/// list of behaviours that go together with a different Recovery.
@MainActor
@Observable
final class JournalModel {
    struct Impact: Equatable, Identifiable {
        var question: JournalQuestion
        var result: JournalImpact.Result

        var id: UUID { question.id }
    }

    private(set) var behaviours: [JournalQuestion] = []
    /// Today's answers by question id. Yes/no is 1 or 0; the check-in is 1 to 5.
    private(set) var answers: [UUID: Double] = [:]
    private(set) var impacts: [Impact] = []
    /// Behaviours that do not have five "yes" and five "no" days yet.
    private(set) var behavioursNeedingMoreDays = 0
    private(set) var errorMessage: String?

    private let store: any JournalStore
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone
    private var cycle: Cycle?

    init(store: any JournalStore, now: @escaping @Sendable () -> Date = { Date() }, timeZone: TimeZone = .current) {
        self.store = store
        self.now = now
        self.timeZone = timeZone
    }

    var readiness: Int? { answers[JournalDefaults.readiness.id].map { Int($0) } }
    var soreness: Int? { answers[JournalDefaults.soreness.id].map { Int($0) } }

    /// Forgets everything read from the database, after "Delete all data". Nothing is written:
    /// the default questions and today's cycle come back the next time the Journal is opened.
    func reset() {
        cycle = nil
        behaviours = []
        answers = [:]
        impacts = []
        behavioursNeedingMoreDays = 0
        errorMessage = nil
    }

    func reload() async {
        do {
            var questions = try await store.questions()
            if questions.isEmpty {
                let defaults = [JournalDefaults.readiness, JournalDefaults.soreness]
                    + JournalDefaults.behaviours.map { JournalQuestion(text: $0, kind: .bool) }
                for question in defaults { try await store.save(question) }
                questions = try await store.questions()
            }
            behaviours = questions.filter { $0.kind == .bool }
            let today = LocalDay(date: now(), timeZone: timeZone)
            let cycle = try await store.cycle(for: today, now: now(), timeZone: timeZone)
            self.cycle = cycle
            answers = Dictionary(
                try await store.entries(cycleID: cycle.id).map { ($0.questionID, $0.value) },
                uniquingKeysWith: { _, last in last }
            )
            try await reloadImpacts(today: today)
            errorMessage = nil
        } catch {
            AppIdentity.logger("journal").error("Loading the journal failed: \(String(describing: error))")
            errorMessage = "Your journal could not be loaded."
        }
    }

    /// Stores one answer for today. Check-in values are kept within 1 to 5.
    func answer(_ question: JournalQuestion, _ value: Double) async {
        guard let cycle else { return }
        let stored = question.kind == .scale ? min(max(value.rounded(), 1), 5) : value
        answers[question.id] = stored
        // Once anything is answered today, behaviours left untouched count as "no".
        var entries = [JournalEntry(cycleID: cycle.id, questionID: question.id, value: stored)]
        for behaviour in behaviours where answers[behaviour.id] == nil {
            answers[behaviour.id] = 0
            entries.append(JournalEntry(cycleID: cycle.id, questionID: behaviour.id, value: 0))
        }
        do {
            try await store.save(entries)
        } catch {
            errorMessage = "That answer could not be saved."
        }
    }

    func addBehaviour(named text: String) async {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !behaviours.contains(where: { $0.text.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        await change { try await $0.save(JournalQuestion(text: name, kind: .bool)) }
    }

    /// Removes a behaviour and every answer to it.
    func deleteBehaviour(_ question: JournalQuestion) async {
        await change { try await $0.deleteQuestion(id: question.id) }
    }

    private func change(_ action: (any JournalStore) async throws -> Void) async {
        do {
            try await action(store)
        } catch {
            errorMessage = "That change could not be saved."
        }
        await reload()
    }

    private func reloadImpacts(today: LocalDay) async throws {
        let recovery = try await store.recoveryByCycle(from: today.adding(days: -JournalImpact.windowDays), to: today)
        var shown: [Impact] = []
        var waiting = 0
        for question in behaviours {
            var yes: [Double] = []
            var no: [Double] = []
            for entry in try await store.entries(questionID: question.id) {
                guard let score = recovery[entry.cycleID] else { continue }
                if entry.value >= 0.5 { yes.append(Double(score)) } else { no.append(Double(score)) }
            }
            guard let result = JournalImpact.analyse(yes: yes, no: no) else {
                waiting += 1
                continue
            }
            if JournalImpact.isWorthShowing(result) { shown.append(Impact(question: question, result: result)) }
        }
        impacts = shown.sorted { abs($0.result.difference) > abs($1.result.difference) }
        behavioursNeedingMoreDays = waiting
    }
}
