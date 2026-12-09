import CoreModels
import Foundation
import Storage
import Testing
@testable import OpenStrain

@Suite struct JournalImpactTests {
    @Test func pValuesMatchStudentsT() {
        #expect(abs(JournalImpact.twoSidedP(t: 2.0, degreesOfFreedom: 10) - 0.07339) < 1e-4)
        #expect(abs(JournalImpact.twoSidedP(t: -2.0, degreesOfFreedom: 10) - 0.07339) < 1e-4)
        #expect(abs(JournalImpact.twoSidedP(t: 2.228, degreesOfFreedom: 10) - 0.05) < 1e-3)
        #expect(abs(JournalImpact.twoSidedP(t: 1.0, degreesOfFreedom: 1) - 0.5) < 1e-9)
        #expect(JournalImpact.twoSidedP(t: 0, degreesOfFreedom: 8) == 1)
        #expect(JournalImpact.twoSidedP(t: 50, degreesOfFreedom: 20) < 1e-12)
        #expect(abs(JournalImpact.incompleteBeta(0.5, 2, 2) - 0.5) < 1e-12)
        #expect(JournalImpact.incompleteBeta(0, 2, 3) == 0 && JournalImpact.incompleteBeta(1, 2, 3) == 1)
    }

    @Test func needsFiveDaysOfEachAnswer() {
        #expect(JournalImpact.analyse(yes: [50, 52, 48, 51], no: [70, 71, 69, 72, 68]) == nil)
        #expect(JournalImpact.analyse(yes: [50, 52, 48, 51, 49], no: [70, 71, 69, 72]) == nil)
    }

    @Test func aClearDifferenceIsShownAndNoiseIsNot() throws {
        let clear = try #require(JournalImpact.analyse(yes: [40, 45, 42, 38, 44], no: [70, 68, 72, 66, 71, 69]))
        #expect(abs(clear.difference - (41.8 - 69.333_333)) < 1e-4)
        #expect(clear.yesDays == 5 && clear.noDays == 6)
        #expect(clear.pValue < 0.001)
        #expect(JournalImpact.isWorthShowing(clear))

        let noise = try #require(JournalImpact.analyse(yes: [60, 40, 75, 52, 66], no: [58, 44, 71, 55, 63]))
        #expect(abs(noise.difference) < 1)
        #expect(noise.pValue > 0.5)
        #expect(!JournalImpact.isWorthShowing(noise))
    }

    @Test func groupsWithoutAnySpreadDoNotDivideByZero() throws {
        let same = try #require(JournalImpact.analyse(yes: [60, 60, 60, 60, 60], no: [60, 60, 60, 60, 60]))
        #expect(same.pValue == 1 && same.difference == 0)
        let apart = try #require(JournalImpact.analyse(yes: [40, 40, 40, 40, 40], no: [60, 60, 60, 60, 60]))
        #expect(apart.pValue == 0 && apart.difference == -20)
    }
}

@MainActor
@Suite struct JournalModelTests {
    let services = AppServices.inMemory()
    let today = Date(timeIntervalSince1970: 1_800_000_000)
    let utc = TimeZone(secondsFromGMT: 0) ?? .current

    private func model() -> JournalModel {
        let today = today
        return JournalModel(store: LiveJournalStore(database: services.database), now: { today }, timeZone: utc)
    }

    @Test func theFirstOpenAddsTheDefaultQuestionsOnce() async throws {
        let first = model()
        await first.reload()
        await first.reload()
        #expect(first.behaviours.map(\.text) == JournalDefaults.behaviours)
        let stored = try await services.journal.questions()
        #expect(stored.count == JournalDefaults.behaviours.count + 2)
        #expect(Set(stored.map(\.id)).isSuperset(of: JournalDefaults.checkInIDs))
        #expect(first.readiness == nil && first.soreness == nil)
        #expect(first.answers.isEmpty)
        #expect(first.errorMessage == nil)
    }

    @Test func checkInAnswersAreStoredForTodayAndClamped() async throws {
        let journal = model()
        await journal.reload()
        await journal.answer(JournalDefaults.readiness, 4)
        await journal.answer(JournalDefaults.soreness, 9)
        #expect(journal.readiness == 4)
        #expect(journal.soreness == 5)

        let reopened = model()
        await reopened.reload()
        #expect(reopened.readiness == 4 && reopened.soreness == 5)
        let day = LocalDay(date: today, timeZone: utc)
        let cycle = try #require(try await services.daily.cycle(wakeDay: day))
        let entries = try await services.journal.entries(cycleID: cycle.id)
        #expect(entries.first { $0.questionID == JournalDefaults.readiness.id }?.value == 4)
    }

    @Test func answeringAnythingCountsUntouchedBehavioursAsNo() async throws {
        let journal = model()
        await journal.reload()
        let alcohol = try #require(journal.behaviours.first { $0.text == "Alcohol" })
        await journal.answer(alcohol, 1)
        #expect(journal.answers[alcohol.id] == 1)
        for other in journal.behaviours where other.id != alcohol.id {
            #expect(journal.answers[other.id] == 0, "\(other.text)")
        }
        await journal.answer(alcohol, 0)
        #expect(journal.answers[alcohol.id] == 0)
    }

    @Test func behavioursCanBeAddedAndDeleted() async throws {
        let journal = model()
        await journal.reload()
        await journal.addBehaviour(named: "  Sauna ")
        await journal.addBehaviour(named: "sauna")
        await journal.addBehaviour(named: "   ")
        #expect(journal.behaviours.map(\.text) == JournalDefaults.behaviours + ["Sauna"])
        let sauna = try #require(journal.behaviours.last)
        await journal.answer(sauna, 1)
        await journal.deleteBehaviour(sauna)
        #expect(journal.behaviours.map(\.text) == JournalDefaults.behaviours)
        #expect(journal.answers[sauna.id] == nil)
    }

    @Test func behavioursThatGoWithADifferentRecoveryAreListed() async throws {
        let journal = model()
        await journal.reload()
        let alcohol = try #require(journal.behaviours.first { $0.text == "Alcohol" })
        let meal = try #require(journal.behaviours.first { $0.text == "Late meal" })
        #expect(journal.impacts.isEmpty)
        #expect(journal.behavioursNeedingMoreDays == journal.behaviours.count)

        let todayDay = LocalDay(date: today, timeZone: utc)
        for offset in 1...12 {
            let day = todayDay.adding(days: -offset)
            let start = try #require(day.start(in: utc))
            let cycle = try await services.daily.save(Cycle(start: start, wakeDay: day, timeZoneID: "UTC"))
            let drank = offset % 2 == 0
            var metrics = DailyMetrics(cycleID: cycle.id, computedAt: today, algoVersion: "test")
            metrics.recovery = (drank ? 40 : 70) + offset % 3
            try await services.daily.save(metrics)
            try await services.journal.save([
                JournalEntry(cycleID: cycle.id, questionID: alcohol.id, value: drank ? 1 : 0),
                JournalEntry(cycleID: cycle.id, questionID: meal.id, value: offset % 3 == 0 ? 1 : 0)
            ])
        }
        await journal.reload()
        #expect(journal.impacts.map(\.question.text) == ["Alcohol"])
        let impact = try #require(journal.impacts.first)
        #expect(impact.result.yesDays == 6 && impact.result.noDays == 6)
        #expect(impact.result.difference < -25)
        #expect(JournalView.describe(impact.result).hasPrefix("Recovery was 30 points lower"))
        #expect(journal.behavioursNeedingMoreDays == journal.behaviours.count - 1, "late meal has only 4 yes days")
    }
}
