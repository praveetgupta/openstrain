import Foundation

/// A calendar date without a time or time zone, e.g. the wake date of a physiological day.
/// Encodes as `"YYYY-MM-DD"`.
public struct LocalDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses `"YYYY-MM-DD"`. Returns nil for anything else, including impossible dates.
    public init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        let candidate = LocalDay(year: year, month: month, day: day)
        guard let date = candidate.start(in: Self.utc), LocalDay(date: date, timeZone: Self.utc) == candidate else {
            return nil
        }
        self = candidate
    }

    /// The calendar date of an instant, as seen in a time zone.
    public init(date: Date, timeZone: TimeZone) {
        let parts = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public var description: String {
        let yearText = String(year)
        return String(repeating: "0", count: max(0, 4 - yearText.count)) + yearText
            + "-" + (month < 10 ? "0" : "") + String(month)
            + "-" + (day < 10 ? "0" : "") + String(day)
    }

    /// Midnight at the start of this day in a time zone. Nil only for an impossible date.
    public func start(in timeZone: TimeZone) -> Date? {
        Self.calendar(timeZone).date(from: DateComponents(year: year, month: month, day: day))
    }

    /// The day `days` later (or earlier, when negative).
    public func adding(days: Int) -> LocalDay {
        let calendar = Self.calendar(Self.utc)
        guard let start = start(in: Self.utc), let shifted = calendar.date(byAdding: .day, value: days, to: start) else {
            return self
        }
        return LocalDay(date: shifted, timeZone: Self.utc)
    }

    /// Whole days from `other` to this day (positive when this day is later).
    public func days(since other: LocalDay) -> Int {
        guard let mine = start(in: Self.utc), let theirs = other.start(in: Self.utc) else { return 0 }
        return Int(((mine.timeIntervalSince(theirs)) / 86_400).rounded())
    }

    public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = LocalDay(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "expected YYYY-MM-DD, got \(text)")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    private static let utc = TimeZone(secondsFromGMT: 0) ?? .gmt

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
