import CoreModels
import Foundation

/// Maps Garmin Health API summaries (the JSON Garmin pushes to a partner backend) to
/// normalised records. Field names follow Garmin's public Health API specification; the
/// fixture is hand-written from it and must be re-checked against a real payload before the
/// connector is enabled.
public enum GarminHealthMapper {
    public struct SleepSummary: Codable, Sendable {
        public struct Range: Codable, Sendable {
            public var startTimeInSeconds: Double
            public var endTimeInSeconds: Double
        }

        public var summaryId: String
        public var startTimeInSeconds: Double
        public var startTimeOffsetInSeconds: Int?
        public var durationInSeconds: Double
        /// Keys: "deep", "light", "rem", "awake".
        public var sleepLevelsMap: [String: [Range]]?
        public var averageRespiration: Double?
    }

    public struct DailySummary: Codable, Sendable {
        public var summaryId: String
        public var calendarDate: String
        public var startTimeInSeconds: Double
        public var restingHeartRateInBeatsPerMinute: Double?
        public var steps: Double?
        public var durationInSeconds: Double?
    }

    public struct HRVSummary: Codable, Sendable {
        public var summaryId: String
        public var calendarDate: String
        public var startTimeInSeconds: Double
        public var durationInSeconds: Double?
        /// Average overnight RMSSD in milliseconds.
        public var lastNightAvg: Double?
    }

    public struct Payload: Codable, Sendable {
        public var sleeps: [SleepSummary]?
        public var dailies: [DailySummary]?
        public var hrv: [HRVSummary]?
    }

    private static let stages: [String: SleepStage] = ["deep": .deep, "light": .light, "rem": .rem, "awake": .awake]

    public static func records(from data: Data) throws -> [NormalizedRecord] {
        records(from: try JSONDecoder().decode(Payload.self, from: data))
    }

    public static func records(from payload: Payload) -> [NormalizedRecord] {
        let origin = CloudMapping.origin(.garmin, name: "Garmin Connect")
        var result: [NormalizedRecord] = []
        for sleep in payload.sleeps ?? [] {
            let start = Date(timeIntervalSince1970: sleep.startTimeInSeconds)
            let end = start.addingTimeInterval(sleep.durationInSeconds)
            var intervals: [SleepStageInterval] = []
            for (name, ranges) in sleep.sleepLevelsMap ?? [:] {
                guard let stage = stages[name] else { continue }
                intervals += ranges.map {
                    SleepStageInterval(
                        start: Date(timeIntervalSince1970: $0.startTimeInSeconds),
                        end: Date(timeIntervalSince1970: $0.endTimeInSeconds), stage: stage
                    )
                }
            }
            if intervals.isEmpty {
                intervals = [SleepStageInterval(start: start, end: end, stage: .asleepUnspecified)]
            }
            let session = SleepSession(
                start: start, end: end,
                timeZoneID: CloudMapping.timeZoneID(offsetSeconds: sleep.startTimeOffsetInSeconds),
                stages: CloudMapping.sorted(intervals)
            )
            result.append(NormalizedRecord(origin: origin, externalID: sleep.summaryId, payload: .sleep(session)))
            if let breaths = sleep.averageRespiration, breaths > 0 {
                let sample = RespiratoryRateSample(timestamp: end, breathsPerMinute: breaths, context: .sleep)
                result.append(NormalizedRecord(
                    origin: origin, externalID: sleep.summaryId + ":respiration", payload: .respiratoryRate(sample)
                ))
            }
        }
        for daily in payload.dailies ?? [] {
            let start = Date(timeIntervalSince1970: daily.startTimeInSeconds)
            if let bpm = daily.restingHeartRateInBeatsPerMinute, bpm > 0, let day = LocalDay(daily.calendarDate) {
                let resting = RestingHeartRate(day: day, timestamp: start, bpm: bpm, method: .device)
                result.append(NormalizedRecord(origin: origin, externalID: daily.summaryId + ":rhr", payload: .restingHR(resting)))
            }
            if let steps = daily.steps, steps > 0 {
                let sample = StepCountSample(
                    start: start, end: start.addingTimeInterval(daily.durationInSeconds ?? 86_400), count: steps
                )
                result.append(NormalizedRecord(origin: origin, externalID: daily.summaryId + ":steps", payload: .steps(sample)))
            }
        }
        for summary in payload.hrv ?? [] {
            guard let rmssd = summary.lastNightAvg, rmssd > 0 else { continue }
            let end = Date(timeIntervalSince1970: summary.startTimeInSeconds + (summary.durationInSeconds ?? 0))
            let sample = HRVSample(timestamp: end, valueMs: rmssd, metric: .rmssd, context: .sleep)
            result.append(NormalizedRecord(origin: origin, externalID: summary.summaryId, payload: .hrv(sample)))
        }
        return result
    }
}
