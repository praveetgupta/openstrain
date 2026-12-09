import Foundation

/// A value in an exported table. Rendered the same way everywhere, independent of the device's
/// language and region, so files open in any spreadsheet or script.
enum ExportValue: Equatable, Sendable {
    case text(String)
    case integer(Int)
    /// A finite number with a fixed count of decimals. Build it with `number(_:decimals:)`.
    case decimal(Double, places: Int)
    case missing

    static func text(_ value: String?) -> ExportValue { value.map(ExportValue.text) ?? .missing }
    static func integer(_ value: Int?) -> ExportValue { value.map(ExportValue.integer) ?? .missing }

    /// A number, or `missing` when there is none or it is not finite.
    static func number(_ value: Double?, decimals: Int) -> ExportValue {
        guard let value, value.isFinite else { return .missing }
        return .decimal(value, places: decimals)
    }

    /// Instant in UTC, ISO 8601: `2026-12-07T01:00:00Z`.
    static func instant(_ date: Date?) -> ExportValue {
        guard let date else { return .missing }
        return .text(date.formatted(.iso8601))
    }

    /// Instant with the offset of a time zone: `2026-12-07T06:30:00+05:30`.
    static func localInstant(_ date: Date?, timeZoneID: String) -> ExportValue {
        guard let date else { return .missing }
        let zone = TimeZone(identifier: timeZoneID) ?? .gmt
        let style = Date.ISO8601FormatStyle(timeZone: zone).timeZoneSeparator(.colon)
        return .text(date.formatted(style))
    }

    /// The cell text in CSV. Text is quoted when it contains a comma, a quote or a line break.
    var csv: String {
        switch self {
        case .missing: return ""
        case .integer(let value): return String(value)
        case .decimal(let value, let places): return String(format: "%.\(places)f", value)
        case .text(let value):
            guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
    }

    /// The value in JSON. Missing is `null`.
    var json: String {
        switch self {
        case .missing: return "null"
        case .integer, .decimal: return csv
        case .text(let value):
            let encoded = (try? JSONEncoder().encode(value)).flatMap { String(bytes: $0, encoding: .utf8) }
            return encoded ?? "null"
        }
    }
}

/// Column names and rows of one exported file.
struct ExportTable: Equatable, Sendable {
    let columns: [String]
    var rows: [[ExportValue]] = []

    var csvHeader: String { columns.joined(separator: ",") + "\n" }

    static func csvLines(_ rows: [[ExportValue]]) -> String {
        rows.map { $0.map(\.csv).joined(separator: ",") + "\n" }.joined()
    }

    var csv: String { csvHeader + Self.csvLines(rows) }

    /// A JSON array with one object per row, keys in column order.
    var json: String {
        let objects = rows.map { row in
            "  {" + zip(columns, row).map { "\"\($0)\": \($1.json)" }.joined(separator: ", ") + "}"
        }
        return "[\n" + objects.joined(separator: ",\n") + "\n]\n"
    }
}
