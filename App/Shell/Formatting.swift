import CoreModels
import Foundation

/// Text formats shared by the score screens.
enum Format {
    /// "7 h 24 min", "45 min".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let hours = minutes / 60
        return hours > 0 ? "\(hours) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// One decimal, as strain is shown.
    static func strain(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    static func range(_ range: ClosedRange<Double>) -> String {
        "\(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded()))"
    }

    /// Clock time in a time zone, in the user's 12- or 24-hour style.
    static func time(_ date: Date, timeZoneID: String) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        return date.formatted(style)
    }

    static func day(_ day: LocalDay) -> String {
        guard let date = day.start(in: .gmt) else { return day.description }
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
