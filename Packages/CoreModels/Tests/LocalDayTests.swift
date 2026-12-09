import CoreModels
import Foundation
import Testing

@Suite struct LocalDayTests {
    private func zone(_ identifier: String) throws -> TimeZone {
        try #require(TimeZone(identifier: identifier))
    }

    @Test(arguments: ["2026-12-07", "2024-02-29", "0999-01-01"])
    func parsesAndFormatsRoundTrip(text: String) throws {
        let day = try #require(LocalDay(text))
        #expect(day.description == text)
    }

    @Test(arguments: ["2026-02-30", "2025-02-29", "2026-13-01", "2026-1-01", "26-12-07", "2026/12/07", "", "2026-12-07T00:00"])
    func rejectsMalformedOrImpossibleDates(text: String) {
        #expect(LocalDay(text) == nil)
    }

    @Test func sameInstantIsADifferentDayInAnotherTimeZone() throws {
        // 2026-12-07 20:00 UTC is already 8 Dec 01:30 in Kolkata and still 7 Dec in Los Angeles.
        let instant = Date(timeIntervalSince1970: 1_796_673_600)
        #expect(LocalDay(date: instant, timeZone: try zone("Asia/Kolkata")) == LocalDay(year: 2026, month: 12, day: 8))
        #expect(LocalDay(date: instant, timeZone: try zone("America/Los_Angeles")) == LocalDay(year: 2026, month: 12, day: 7))
    }

    @Test func startIsLocalMidnight() throws {
        let kolkata = try zone("Asia/Kolkata")
        let day = LocalDay(year: 2026, month: 12, day: 8)
        let start = try #require(day.start(in: kolkata))
        #expect(LocalDay(date: start, timeZone: kolkata) == day)
        #expect(LocalDay(date: start.addingTimeInterval(-1), timeZone: kolkata) == LocalDay(year: 2026, month: 12, day: 7))
    }

    @Test func addingDaysCrossesMonthYearAndLeapDay() {
        #expect(LocalDay(year: 2026, month: 12, day: 31).adding(days: 1) == LocalDay(year: 2027, month: 1, day: 1))
        #expect(LocalDay(year: 2024, month: 2, day: 28).adding(days: 1) == LocalDay(year: 2024, month: 2, day: 29))
        #expect(LocalDay(year: 2026, month: 3, day: 1).adding(days: -1) == LocalDay(year: 2026, month: 2, day: 28))
        #expect(LocalDay(year: 2026, month: 12, day: 7).adding(days: 0) == LocalDay(year: 2026, month: 12, day: 7))
    }

    @Test func daysSinceIsSignedAndIgnoresDaylightSaving() {
        let march = LocalDay(year: 2026, month: 3, day: 1)
        #expect(LocalDay(year: 2026, month: 4, day: 1).days(since: march) == 31)
        #expect(march.days(since: LocalDay(year: 2026, month: 4, day: 1)) == -31)
        #expect(march.days(since: march) == 0)
    }

    @Test func ordersChronologically() {
        let days = [
            LocalDay(year: 2027, month: 1, day: 1),
            LocalDay(year: 2026, month: 12, day: 31),
            LocalDay(year: 2026, month: 2, day: 28)
        ]
        #expect(days.sorted().map(\.description) == ["2026-02-28", "2026-12-31", "2027-01-01"])
    }

    @Test func encodesAsAPlainString() throws {
        let data = try JSONEncoder().encode([LocalDay(year: 2026, month: 12, day: 7)])
        #expect(String(bytes: data, encoding: .utf8) == "[\"2026-12-07\"]")
        #expect(try JSONDecoder().decode([LocalDay].self, from: data) == [LocalDay(year: 2026, month: 12, day: 7)])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([LocalDay].self, from: Data("[\"2026-02-31\"]".utf8))
        }
    }
}
