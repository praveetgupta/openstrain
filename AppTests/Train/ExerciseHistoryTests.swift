import CoreModels
import ExerciseLibrary
import Foundation
import Scoring
import Testing
@testable import OpenStrain

@MainActor
@Suite struct ExerciseHistoryTests {
    let clock = TestClock()
    let environment: TrainEnvironment
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.firstWeekday = 2
        return calendar
    }()

    init() throws {
        let clock = clock
        environment = try TrainEnvironment.inMemory(now: { clock.now })
    }

    private func log(_ text: String) async throws {
        let model = TrainFixture.model(environment, clock: clock)
        #expect(await model.applyQuickLog(text))
        clock.advance(by: 1800)
        _ = try #require(await model.finish())
    }

    @Test func sessionsAreNewestFirstWithTheirBestEstimateAndVolume() async throws {
        try await log("bench 20x10 warmup, bench 80x8x2")
        clock.advance(by: 2 * 86_400)
        try await log("bench 85x5, bench 80x8")
        let model = ExerciseDetailModel(exerciseID: TrainFixture.bench, environment: environment)
        await model.reload()
        #expect(model.sessions.count == 2)
        let latest = try #require(model.sessions.first)
        #expect(latest.sets.map(\.weightKg) == [85, 80])
        let latestEstimate: Double = latest.bestE1RM ?? 0
        let expectedEstimate: Double = 80 * (1 + 8.0 / 30)
        #expect(abs(latestEstimate - expectedEstimate) < 1e-9)
        #expect(latest.volumeKg == 1065)
        let first = try #require(model.sessions.last)
        #expect(first.sets.count == 2, "the warm-up is left out")
        #expect(first.volumeKg == 1280)
        #expect(first.date < latest.date)
        #expect(model.trend.map(\.workoutID) == [first.workoutID, latest.workoutID])
        #expect(!model.failed)
    }

    @Test func recordsShowTheBestOfEachKind() async throws {
        try await log("bench 80x8x2")
        clock.advance(by: 86_400)
        try await log("bench 90x3, bench 80x10")
        let model = ExerciseDetailModel(exerciseID: TrainFixture.bench, environment: environment)
        await model.reload()
        let byKind = Dictionary(model.records.map { ($0.kind, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(model.records.count == 4)
        #expect(byKind[.weight]?.value == 90)
        let bestEstimate: Double = byKind[.e1rm]?.value ?? 0
        let expectedEstimate: Double = 80 * (1 + 10.0 / 30)
        #expect(abs(bestEstimate - expectedEstimate) < 1e-9)
        #expect(byKind[.repsAtWeight]?.atWeightKg == 90)
        #expect(byKind[.repsAtWeight]?.value == 3)
        #expect(byKind[.volumeSession]?.value == 1280)
    }

    @Test func theTrendChartIsSummarisedInWordsForVoiceOver() {
        func session(_ estimate: Double?) -> ExerciseSession {
            ExerciseSession(workoutID: UUID(), date: Date(timeIntervalSince1970: 0), sets: [], bestE1RM: estimate, volumeKg: 0)
        }
        let trend = [session(105), session(118.25), session(112)]
        #expect(ExerciseDetailView.trendSummary(trend, unit: .kilograms) == "From 105 kg to 112 kg, best 118.3 kg.")
        #expect(ExerciseDetailView.trendSummary(trend, unit: .pounds) == "From 231.5 lb to 246.9 lb, best 260.7 lb.")
        #expect(ExerciseDetailView.trendSummary([], unit: .kilograms).isEmpty)
        #expect(ExerciseDetailView.trendSummary([session(nil)], unit: .kilograms).isEmpty)
    }

    @Test func anExerciseWithoutSetsHasAnEmptyHistory() async {
        let model = ExerciseDetailModel(exerciseID: TrainFixture.squat, environment: environment)
        await model.reload()
        #expect(model.sessions.isEmpty && model.records.isEmpty && model.trend.isEmpty)
        #expect(ExerciseHistory.bestRecords([]).isEmpty)
    }

    @Test func aMonthIsLaidOutInWeeksFromTheCalendarsFirstWeekday() {
        let december = MonthGrid(containing: LocalDay(year: 2026, month: 12, day: 8), calendar: utc)
        #expect(december.cells.count == 35)
        #expect(december.cells[0] == nil, "1 Dec 2026 is a Tuesday: one empty cell before it")
        #expect(december.cells[1] == LocalDay(year: 2026, month: 12, day: 1))
        #expect(december.cells.compactMap { $0 }.count == 31)
        #expect(december.weekdaySymbols.count == 7 && december.weekdaySymbols.first == "M")
        #expect(december.firstDay == LocalDay(year: 2026, month: 12, day: 1))
        #expect(december.lastDay == LocalDay(year: 2026, month: 12, day: 31))

        var sundayFirst = utc
        sundayFirst.firstWeekday = 1
        let sunday = MonthGrid(containing: LocalDay(year: 2026, month: 12, day: 8), calendar: sundayFirst)
        #expect(sunday.cells.prefix(2).allSatisfy { $0 == nil })
        #expect(sunday.cells[2] == LocalDay(year: 2026, month: 12, day: 1))
        #expect(sunday.weekdaySymbols.first == "S")

        let february = MonthGrid(containing: LocalDay(year: 2027, month: 2, day: 10), calendar: utc)
        #expect(february.cells.count == 28, "Feb 2027 starts on a Monday")
        #expect(february.cells.allSatisfy { $0 != nil })
        #expect(december.shifted(by: 1) == LocalDay(year: 2027, month: 1, day: 1))
        #expect(december.shifted(by: -12) == LocalDay(year: 2025, month: 12, day: 1))
        let january = MonthGrid(containing: LocalDay(year: 2027, month: 1, day: 3), calendar: utc)
        #expect(january.shifted(by: -1) == LocalDay(year: 2026, month: 12, day: 1))
    }

    @Test func historyShowsAMonthAndNarrowsToADay() async throws {
        try await log("bench 80x8")
        clock.advance(by: 86_400)
        try await log("squat 100x5")
        clock.advance(by: 40 * 86_400)
        try await log("bench 82.5x8")

        let model = WorkoutHistoryModel(environment: environment, calendar: utc)
        await model.reload()
        #expect(model.isCurrentMonth)
        #expect(model.workouts.count == 1)
        #expect(model.workoutDays == [LocalDay(date: clock.now, timeZone: utc.timeZone)])
        await model.showMonth(offsetBy: 1)
        #expect(model.isCurrentMonth, "there is no month after the current one")

        await model.showMonth(offsetBy: -1)
        #expect(!model.isCurrentMonth)
        #expect(model.workouts.count == 2)
        #expect(model.listed.count == 2)
        #expect(model.listed.first?.id == model.workouts.last?.id, "newest first")
        let firstDay = model.day(of: try #require(model.workouts.first))
        model.toggle(firstDay)
        #expect(model.listed.count == 1)
        model.toggle(firstDay)
        #expect(model.selectedDay == nil && model.listed.count == 2)

        await model.delete(try #require(model.workouts.first))
        #expect(model.workouts.count == 1)
        #expect(!model.title.isEmpty)
    }
}
