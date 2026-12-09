import CoreModels
import Foundation
import Observation

/// A month laid out in weeks for the history calendar.
struct MonthGrid: Equatable, Sendable {
    var year: Int
    var month: Int
    /// One entry per cell, row by row. `nil` cells pad the first and last week.
    var cells: [LocalDay?]
    /// Short weekday names in the calendar's order, starting with its first weekday.
    var weekdaySymbols: [String]

    /// The month that contains `day`, laid out for a calendar (its first weekday and time zone).
    init(containing day: LocalDay, calendar: Calendar) {
        year = day.year
        month = day.month
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        weekdaySymbols = Array(symbols[shift...] + symbols[..<shift])
        guard let first = calendar.date(from: DateComponents(year: day.year, month: day.month, day: 1)),
              let dayCount = calendar.range(of: .day, in: .month, for: first)?.count else {
            cells = []
            return
        }
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var result: [LocalDay?] = Array(repeating: nil, count: leading)
        result += (1...dayCount).map { LocalDay(year: day.year, month: day.month, day: $0) }
        result += Array(repeating: nil, count: (7 - result.count % 7) % 7)
        cells = result
    }

    var firstDay: LocalDay { LocalDay(year: year, month: month, day: 1) }
    var lastDay: LocalDay { cells.compactMap { $0 }.last ?? firstDay }

    /// The first day of the month `offset` months away.
    func shifted(by offset: Int) -> LocalDay {
        let index = year * 12 + (month - 1) + offset
        return LocalDay(year: index / 12, month: index % 12 + 1, day: 1)
    }
}

/// Strength workouts of one month, for the history calendar on the Train tab.
@MainActor
@Observable
final class WorkoutHistoryModel {
    private(set) var grid: MonthGrid
    private(set) var workouts: [Workout] = []
    private(set) var failed = false
    var selectedDay: LocalDay?

    let environment: TrainEnvironment
    private let calendar: Calendar

    init(environment: TrainEnvironment, calendar: Calendar = .current) {
        self.environment = environment
        self.calendar = calendar
        grid = MonthGrid(containing: LocalDay(date: environment.now(), timeZone: calendar.timeZone), calendar: calendar)
    }

    var title: String {
        guard let date = grid.firstDay.start(in: calendar.timeZone) else { return "" }
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// Whether the month shown is the current one (there is nothing later to page to).
    var isCurrentMonth: Bool {
        let today = LocalDay(date: environment.now(), timeZone: calendar.timeZone)
        return today.year == grid.year && today.month == grid.month
    }

    func day(of workout: Workout) -> LocalDay {
        LocalDay(date: workout.start, timeZone: calendar.timeZone)
    }

    var workoutDays: Set<LocalDay> { Set(workouts.map(day(of:))) }

    /// The month's workouts, newest first, narrowed to the selected day when there is one.
    var listed: [Workout] {
        let all = workouts.reversed()
        guard let selectedDay else { return Array(all) }
        return all.filter { day(of: $0) == selectedDay }
    }

    func showMonth(offsetBy offset: Int) async {
        guard offset < 0 || !isCurrentMonth else { return }
        grid = MonthGrid(containing: grid.shifted(by: offset), calendar: calendar)
        selectedDay = nil
        await reload()
    }

    func toggle(_ day: LocalDay) {
        selectedDay = selectedDay == day ? nil : day
    }

    func reload() async {
        guard let from = grid.firstDay.start(in: calendar.timeZone),
              let to = grid.lastDay.adding(days: 1).start(in: calendar.timeZone) else { return }
        do {
            workouts = try await environment.store.strengthWorkouts(from: from, to: to)
            failed = false
        } catch {
            AppIdentity.logger("train").error("Loading workout history failed: \(String(describing: error))")
            failed = true
        }
    }

    func delete(_ workout: Workout) async {
        do {
            try await environment.store.deleteWorkout(id: workout.id)
        } catch {
            failed = true
        }
        await reload()
        await environment.workoutsChanged()
    }
}
