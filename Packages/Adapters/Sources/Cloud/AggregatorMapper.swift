import CoreModels
import Foundation

// The wire types below mirror the nesting of the JSON they decode.
// swiftlint:disable nesting

/// Maps an aggregator's unified sleep and daily payloads to normalised records. The shape
/// follows the public schema of one such service (Terra's `sleep` and `daily` data models);
/// other aggregators need their own small mapper behind the same connector. The fixture is
/// hand-written from the public schema, never real user data.
public enum AggregatorMapper {
    public struct Sleep: Codable, Sendable {
        public struct Metadata: Codable, Sendable {
            public var startTime: String
            public var endTime: String
            public var isNap: Bool?

            enum CodingKeys: String, CodingKey {
                case startTime = "start_time"
                case endTime = "end_time"
                case isNap = "is_nap"
            }
        }

        public struct StageSample: Codable, Sendable {
            public var timestamp: String
            /// 1 awake, 2 sleeping (stage unknown), 4 light, 5 deep, 6 REM. Other values are ignored.
            public var level: Int
        }

        public var metadata: Metadata
        public var hypnogram: [StageSample]?
        public var restingHeartRate: Double?
        public var averageHRVRMSSD: Double?
        public var averageBreathsPerMinute: Double?

        enum CodingKeys: String, CodingKey {
            case metadata, hypnogram
            case restingHeartRate = "resting_hr_bpm"
            case averageHRVRMSSD = "avg_hrv_rmssd"
            case averageBreathsPerMinute = "avg_breaths_per_min"
        }
    }

    public struct Payload: Codable, Sendable {
        /// The device or service behind the aggregator, for example "NOISE" or "LUNA".
        public var provider: String
        public var sleep: [Sleep]
    }

    private static let stages: [Int: SleepStage] = [1: .awake, 2: .asleepUnspecified, 4: .light, 5: .deep, 6: .rem]

    public static func records(from data: Data) throws -> [NormalizedRecord] {
        records(from: try JSONDecoder().decode(Payload.self, from: data))
    }

    public static func records(from payload: Payload) -> [NormalizedRecord] {
        let origin = CloudMapping.origin(.aggregator, name: payload.provider)
        var result: [NormalizedRecord] = []
        for sleep in payload.sleep {
            guard let start = CloudMapping.instant(sleep.metadata.startTime),
                  let end = CloudMapping.instant(sleep.metadata.endTime), end > start else { continue }
            let id = "\(payload.provider):\(Int(start.timeIntervalSince1970))"
            let session = SleepSession(
                start: start, end: end, timeZoneID: "UTC", isNap: sleep.metadata.isNap ?? false,
                stages: stageIntervals(sleep.hypnogram ?? [], start: start, end: end)
            )
            result.append(NormalizedRecord(origin: origin, externalID: id + ":sleep", payload: .sleep(session)))
            if let bpm = sleep.restingHeartRate, bpm > 0 {
                let day = LocalDay(date: end, timeZone: TimeZone(identifier: "UTC") ?? .current)
                let resting = RestingHeartRate(day: day, timestamp: end, bpm: bpm, method: .device)
                result.append(NormalizedRecord(origin: origin, externalID: id + ":rhr", payload: .restingHR(resting)))
            }
            if let rmssd = sleep.averageHRVRMSSD, rmssd > 0 {
                let sample = HRVSample(timestamp: end, valueMs: rmssd, metric: .rmssd, context: .sleep)
                result.append(NormalizedRecord(origin: origin, externalID: id + ":hrv", payload: .hrv(sample)))
            }
            if let breaths = sleep.averageBreathsPerMinute, breaths > 0 {
                let sample = RespiratoryRateSample(timestamp: end, breathsPerMinute: breaths, context: .sleep)
                result.append(NormalizedRecord(origin: origin, externalID: id + ":respiration", payload: .respiratoryRate(sample)))
            }
        }
        return result
    }

    /// A hypnogram is a list of "stage from this instant on" samples: each lasts until the next
    /// one, the last until the end of the sleep. Without one the whole sleep is unstaged.
    private static func stageIntervals(_ samples: [Sleep.StageSample], start: Date, end: Date) -> [SleepStageInterval] {
        let points = samples
            .compactMap { sample in CloudMapping.instant(sample.timestamp).map { ($0, stages[sample.level]) } }
            .sorted { $0.0 < $1.0 }
        guard !points.isEmpty else {
            return [SleepStageInterval(start: start, end: end, stage: .asleepUnspecified)]
        }
        var intervals: [SleepStageInterval] = []
        for (index, point) in points.enumerated() {
            guard let stage = point.1 else { continue }
            let until = index + 1 < points.count ? points[index + 1].0 : end
            intervals.append(SleepStageInterval(start: point.0, end: until, stage: stage))
        }
        return CloudMapping.sorted(intervals)
    }
}
// swiftlint:enable nesting
