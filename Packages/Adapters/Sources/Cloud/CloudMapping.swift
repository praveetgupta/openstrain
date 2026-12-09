import CoreModels
import Foundation

/// Helpers shared by the cloud mapping layers. Everything here is pure.
enum CloudMapping {
    static func origin(_ kind: SourceKind, name: String) -> RecordOrigin {
        RecordOrigin(kind: kind, sourceName: name)
    }

    /// Parses an ISO 8601 instant with or without fractional seconds, for example
    /// `2026-12-01T23:10:00.000+05:30` or `2026-12-01T17:40:00Z`.
    static func instant(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    /// Stage intervals sorted by start, without empty ones.
    static func sorted(_ stages: [SleepStageInterval]) -> [SleepStageInterval] {
        stages.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
    }

    static func timeZoneID(offsetSeconds: Int?) -> String {
        offsetSeconds.flatMap { TimeZone(secondsFromGMT: $0)?.identifier } ?? "UTC"
    }
}
