import CoreModels
import Foundation

/// Maps Fitbit-style resources (sleep log, daily resting heart rate, daily HRV), which the
/// Google Health API serves for Fitbit devices, to normalised records. The shapes follow the
/// public Fitbit Web API reference; the fixture is hand-written from it. Google's newer API may
/// rename fields: re-check against the live reference before the connector is enabled.
public enum GoogleHealthMapper {
    public struct SleepLog: Codable, Sendable {
        public struct Level: Codable, Sendable {
            /// Local wall-clock time without a zone, for example `2026-12-01T23:10:00.000`.
            public var dateTime: String
            /// "deep", "light", "rem", "wake" (stages) or "asleep", "restless", "awake" (classic).
            public var level: String
            public var seconds: Double
        }

        public struct Levels: Codable, Sendable {
            public var data: [Level]
        }

        public var logId: Int
        public var isMainSleep: Bool
        public var startTime: String
        public var endTime: String
        public var levels: Levels
    }

    public struct HeartDay: Codable, Sendable {
        public struct Value: Codable, Sendable {
            public var restingHeartRate: Double?
        }

        public var dateTime: String
        public var value: Value
    }

    public struct HRVDay: Codable, Sendable {
        public struct Value: Codable, Sendable {
            public var dailyRmssd: Double?
        }

        public var dateTime: String
        public var value: Value
    }

    public struct Payload: Codable, Sendable {
        public var sleep: [SleepLog]?
        public var activitiesHeart: [HeartDay]?
        public var hrv: [HRVDay]?

        enum CodingKeys: String, CodingKey {
            case sleep, hrv
            case activitiesHeart = "activities-heart"
        }
    }

    private static let stages: [String: SleepStage] = [
        "deep": .deep, "light": .light, "rem": .rem, "wake": .awake,
        "asleep": .asleepUnspecified, "restless": .awake, "awake": .awake
    ]

    /// - Parameter timeZone: the user's zone; the resources carry local times without one.
    public static func records(from data: Data, timeZone: TimeZone) throws -> [NormalizedRecord] {
        records(from: try JSONDecoder().decode(Payload.self, from: data), timeZone: timeZone)
    }

    public static func records(from payload: Payload, timeZone: TimeZone) -> [NormalizedRecord] {
        let origin = CloudMapping.origin(.googleHealth, name: "Google Health")
        let parser = localParser(timeZone)
        var result: [NormalizedRecord] = []
        for log in payload.sleep ?? [] {
            guard let start = parser.date(from: log.startTime), let end = parser.date(from: log.endTime) else { continue }
            let intervals = log.levels.data.compactMap { level -> SleepStageInterval? in
                guard let from = parser.date(from: level.dateTime), let stage = stages[level.level] else { return nil }
                return SleepStageInterval(start: from, end: from.addingTimeInterval(level.seconds), stage: stage)
            }
            let session = SleepSession(
                start: start, end: end, timeZoneID: timeZone.identifier, isNap: !log.isMainSleep,
                stages: CloudMapping.sorted(intervals)
            )
            result.append(NormalizedRecord(origin: origin, externalID: "sleep:\(log.logId)", payload: .sleep(session)))
        }
        for day in payload.activitiesHeart ?? [] {
            guard let bpm = day.value.restingHeartRate, bpm > 0, let localDay = LocalDay(day.dateTime),
                  let start = localDay.start(in: timeZone) else { continue }
            let resting = RestingHeartRate(day: localDay, timestamp: start, bpm: bpm, method: .device)
            result.append(NormalizedRecord(origin: origin, externalID: "rhr:\(day.dateTime)", payload: .restingHR(resting)))
        }
        for day in payload.hrv ?? [] {
            guard let rmssd = day.value.dailyRmssd, rmssd > 0, let localDay = LocalDay(day.dateTime),
                  let start = localDay.start(in: timeZone) else { continue }
            let sample = HRVSample(timestamp: start, valueMs: rmssd, metric: .rmssd, context: .sleep)
            result.append(NormalizedRecord(origin: origin, externalID: "hrv:\(day.dateTime)", payload: .hrv(sample)))
        }
        return result
    }

    private static func localParser(_ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return formatter
    }
}
