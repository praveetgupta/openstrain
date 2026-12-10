import CoreModels
import Foundation

/// Estimates an overnight sleep interval from heart rate. Both a sustained drop and a
/// sustained rise are required. A flat recording or the end of reception is insufficient.
public enum HROnlySleepDetector {
    private static let epochSeconds: TimeInterval = 300

    private struct Epoch {
        var seconds = Set<Int>()
        var count = 0
        var total = 0.0
        var squares = 0.0
        var mean: Double { total / Double(count) }
        var deviation: Double { max(0, squares / Double(count) - mean * mean).squareRoot() }
        var covered: Bool { seconds.count >= 7 }

        mutating func add(_ bpm: Double, elapsed: TimeInterval) {
            seconds.insert(Int(elapsed) / 30)
            total += bpm
            squares += bpm * bpm
            count += 1
        }
    }

    public static func sessions(
        heartRate: [HeartRateSample],
        excluding explicit: [SleepSession],
        timeZone: TimeZone,
        now: Date
    ) -> [SleepSession] {
        guard !heartRate.isEmpty else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var groups: [LocalDay: [HeartRateSample]] = [:]
        // The scorer already loads heart rate chronologically. Derive the overnight window once
        // per day rather than running a calendar conversion for every one-second notification.
        var window: DateInterval?
        var day: LocalDay?
        for sample in heartRate where (30...220).contains(sample.bpm) && sample.timestamp <= now {
            if window?.contains(sample.timestamp) != true {
                let local = LocalDay(date: sample.timestamp, timeZone: timeZone)
                let hour = calendar.component(.hour, from: sample.timestamp)
                if hour >= 12, hour < 19 { continue }
                let wakeDay = hour >= 19 ? local.adding(days: 1) : local
                day = wakeDay
                window = night(wakeDay, calendar: calendar)
            }
            if let day, window?.contains(sample.timestamp) == true { groups[day, default: []].append(sample) }
        }
        return groups.keys.sorted().compactMap { day in
            guard let window = night(day, calendar: calendar), let samples = groups[day],
                  !explicit.contains(where: { coversNight($0, day: day, window: window, timeZone: timeZone) })
            else { return nil }
            return estimate(samples, window: window, timeZone: timeZone)
        }
    }

    private static func night(_ day: LocalDay, calendar: Calendar) -> DateInterval? {
        guard let previous = day.adding(days: -1).start(in: calendar.timeZone), let midnight = day.start(in: calendar.timeZone),
              let start = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: previous),
              let end = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: midnight)
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func coversNight(_ session: SleepSession, day: LocalDay, window: DateInterval, timeZone: TimeZone) -> Bool {
        guard !session.isNap, session.end > session.start else { return false }
        let overlap = min(session.end, window.end).timeIntervalSince(max(session.start, window.start))
        return overlap >= 3_600 || LocalDay(date: session.end, timeZone: timeZone) == day
    }

    private static func estimate(_ samples: [HeartRateSample], window: DateInterval, timeZone: TimeZone) -> SleepSession? {
        var epochs = Array(repeating: Epoch(), count: Int(window.duration / epochSeconds))
        for sample in samples {
            let elapsed = sample.timestamp.timeIntervalSince(window.start)
            let index = Int(elapsed / epochSeconds)
            guard epochs.indices.contains(index), elapsed >= 0 else { continue }
            epochs[index].add(sample.bpm, elapsed: elapsed.truncatingRemainder(dividingBy: epochSeconds))
        }
        let quietMeans = epochs.filter { $0.covered && $0.deviation <= 4.5 }.map(\.mean).sorted()
        guard quietMeans.count >= 36 else { return nil }
        let floor = quietMeans[quietMeans.count / 4]
        let quiet = epochs.map { $0.covered && $0.deviation <= 4.5 && $0.mean <= floor + 5 }
        var best: Range<Int>?
        for start in quiet.indices.dropFirst(3) where quiet[start] && !quiet[start - 1] {
            guard start + 2 < quiet.endIndex, quiet[start..<(start + 3)].allSatisfy({ $0 }),
                  transition(epochs, around: max(0, start - 6)..<start, floor: floor) else { continue }
            var lastQuiet = start
            for index in (start + 1)..<quiet.endIndex {
                if !epochs[index].covered || index - lastQuiet > 4 { break }
                if quiet[index] { lastQuiet = index }
            }
            let stop = lastQuiet + 1
            let span = start..<stop
            guard span.count >= 36, quiet[span].filter({ $0 }).count * 5 >= span.count * 4,
                  transition(epochs, around: stop..<min(quiet.endIndex, stop + 6), floor: floor),
                  span.count > (best?.count ?? 0)
            else { continue }
            best = span
        }
        guard let best else { return nil }
        let start = window.start.addingTimeInterval(Double(best.lowerBound) * epochSeconds)
        let end = window.start.addingTimeInterval(Double(best.upperBound) * epochSeconds)
        return SleepSession(
            start: start, end: end, timeZoneID: timeZone.identifier,
            stages: [SleepStageInterval(start: start, end: end, stage: .asleepUnspecified)]
        )
    }

    private static func transition(_ epochs: [Epoch], around range: Range<Int>, floor: Double) -> Bool {
        epochs[range].filter { $0.covered && $0.mean >= floor + 7 }.count >= 3
    }
}
