import CoreModels
import Foundation

/// Turns Apple Health samples into normalised records. Pure: no HealthKit, no clock.
public enum HealthKitNormalizer {
    /// Stage samples further apart than this belong to different sleep sessions.
    public static let sleepSessionGapSeconds: TimeInterval = 3600
    /// A session with less sleep than this that starts and ends during the day is a nap.
    public static let napMaxAsleepSeconds: TimeInterval = 3 * 3600

    public static func origin(_ source: HKSourceInfo) -> RecordOrigin {
        RecordOrigin(
            kind: .healthkit,
            sourceName: source.sourceName,
            bundleIdentifier: source.bundleIdentifier,
            productType: source.productType,
            deviceName: source.deviceName,
            deviceManufacturer: source.deviceManufacturer,
            deviceModel: source.deviceModel
        )
    }

    /// Records for every sample type except sleep (see `sleepRecords`). Samples without a usable
    /// value are dropped.
    public static func records(from samples: [HealthSample], defaultTimeZone: TimeZone) -> [NormalizedRecord] {
        samples.compactMap { sample -> NormalizedRecord? in
            let zone = sample.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? defaultTimeZone
            guard let payload = payload(for: sample, zone: zone) else { return nil }
            return NormalizedRecord(origin: origin(sample.source), externalID: sample.id, payload: payload)
        }
    }

    private static func payload(for sample: HealthSample, zone: TimeZone) -> NormalizedRecord.Payload? {
        switch sample.dataType {
        case .heartRate:
            return finite(sample.value).map { .heartRate(HeartRateSample(timestamp: sample.start, bpm: $0)) }
        case .hrv:
            return finite(sample.value).map { .hrv(HRVSample(timestamp: sample.start, valueMs: $0, metric: .sdnn)) }
        case .restingHR:
            return finite(sample.value).map {
                .restingHR(RestingHeartRate(day: LocalDay(date: sample.start, timeZone: zone), timestamp: sample.start, bpm: $0, method: .device))
            }
        case .respiratoryRate:
            return finite(sample.value).map { .respiratoryRate(RespiratoryRateSample(timestamp: sample.start, breathsPerMinute: $0)) }
        case .spo2:
            return finite(sample.value).map { .spo2(SpO2Sample(timestamp: sample.start, percent: $0)) }
        case .wristTemperature:
            return finite(sample.value).map {
                .wristTemperature(WristTemperatureSample(day: LocalDay(date: sample.end, timeZone: zone), timestamp: sample.end, celsius: $0, kind: .absolute))
            }
        case .vo2max:
            return finite(sample.value).map { .vo2max(VO2MaxSample(timestamp: sample.start, mlPerKgMin: $0)) }
        case .steps:
            return finite(sample.value).map { .steps(StepCountSample(start: sample.start, end: sample.end, count: $0)) }
        case .activeEnergy:
            return finite(sample.value).map { .activeEnergy(ActiveEnergySample(start: sample.start, end: sample.end, kilocalories: $0)) }
        case .bodyMass:
            return finite(sample.value).map { .bodyMass(BodyMassSample(timestamp: sample.start, kilograms: $0)) }
        case .rrIntervals:
            let intervals = rrIntervals(from: sample)
            return intervals.isEmpty ? nil : .rrIntervals(intervals)
        case .workouts:
            guard let details = sample.workout, sample.end > sample.start else { return nil }
            return .workout(Workout(
                start: sample.start,
                end: sample.end,
                timeZoneID: zone.identifier,
                type: details.type,
                averageHeartRate: details.averageHeartRate,
                maxHeartRate: details.maxHeartRate,
                kilocalories: details.kilocalories,
                distanceMeters: details.distanceMeters
            ))
        case .sleep, .menstrualFlow:
            return nil
        }
    }

    /// Beat-to-beat intervals of one heartbeat series. An interval that follows a gap is skipped.
    static func rrIntervals(from sample: HealthSample) -> [RRInterval] {
        guard let beats = sample.beats, beats.count > 1 else { return [] }
        var intervals: [RRInterval] = []
        for index in 1..<beats.count where !beats[index].precededByGap {
            let milliseconds = (beats[index].offset - beats[index - 1].offset) * 1000
            if milliseconds > 0 {
                intervals.append(RRInterval(timestamp: sample.start.addingTimeInterval(beats[index].offset), ms: milliseconds))
            }
        }
        return intervals
    }

    /// Groups sleep-stage samples into sessions, one list per source.
    ///
    /// Samples of one source are joined into a session while the gap between them is at most
    /// `sleepSessionGapSeconds`. A session is a nap when it has less than `napMaxAsleepSeconds`
    /// of sleep and lies between 08:00 and 21:00 local time.
    public static func sleepRecords(from samples: [HealthSample], defaultTimeZone: TimeZone) -> [NormalizedRecord] {
        let stageSamples = samples.filter { $0.dataType == .sleep && $0.sleepStage != nil && $0.end > $0.start }
        var records: [NormalizedRecord] = []
        for (source, group) in Dictionary(grouping: stageSamples, by: \.source) {
            var current: [HealthSample] = []
            var currentEnd = Date.distantPast
            func close() {
                guard let first = current.first else { return }
                let zone = first.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? defaultTimeZone
                let stages = current.compactMap { sample in
                    sample.sleepStage.map { SleepStageInterval(start: sample.start, end: sample.end, stage: $0) }
                }
                var session = SleepSession(start: first.start, end: currentEnd, timeZoneID: zone.identifier, stages: stages)
                session.isNap = isNap(session, zone: zone)
                records.append(NormalizedRecord(origin: origin(source), payload: .sleep(session)))
            }
            for sample in group.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
                if !current.isEmpty, sample.start.timeIntervalSince(currentEnd) > sleepSessionGapSeconds {
                    close()
                    current = []
                }
                current.append(sample)
                currentEnd = max(currentEnd, sample.end)
            }
            close()
        }
        return records.sorted { lhs, rhs in
            guard case .sleep(let first) = lhs.payload, case .sleep(let second) = rhs.payload else { return false }
            return first.end < second.end
        }
    }

    private static func isNap(_ session: SleepSession, zone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let startHour = calendar.component(.hour, from: session.start)
        let endHour = calendar.component(.hour, from: session.end)
        let sameDay = calendar.isDate(session.start, inSameDayAs: session.end)
        return session.asleepSeconds < napMaxAsleepSeconds && sameDay && startHour >= 8 && endHour < 21
    }

    private static func finite(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite ? $0 : nil }
    }
}
