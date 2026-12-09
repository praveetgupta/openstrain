import CoreModels
import Foundation

/// Builds a plausible wearable history: nightly sleep with stages, heart rate around the clock,
/// overnight HRV, breathing, blood oxygen and wrist temperature, daily steps and energy, and a
/// weekly training pattern. A hidden daily "stress" level ties the signals together, so hard
/// days and short nights are followed by lower HRV and a higher resting heart rate, as in real
/// data. Everything derives from the seed: no wall clock, no system randomness.
struct SampleDataGenerator {
    let days: Int
    let now: Date
    let timeZone: TimeZone
    let seed: UInt64

    private struct Plan {
        let kind: WorkoutType
        let startHour: Double
        let minutes: Double
        let effort: Double
    }

    func generate() -> SampleDataSet {
        var random = SeededRandom(seed: seed)
        var data = SampleDataSet()
        let today = LocalDay(date: now, timeZone: timeZone)
        var stress = 0.0
        var hardYesterday = false
        var shortNight = false
        var fitness = 44.0
        var mass = 72.0

        for offset in stride(from: max(days, 1) - 1, through: 0, by: -1) {
            let day = today.adding(days: -offset)
            guard let midnight = day.start(in: timeZone) else { continue }
            let weekday = Calendar(identifier: .gregorian).component(.weekday, from: midnight.addingTimeInterval(43_200))

            stress = 0.5 * stress + random.normal(sd: 0.6) + (hardYesterday ? 0.5 : 0) + (shortNight ? 0.6 : 0)
            let restingBPM = 54 + 2.0 * stress + random.normal(sd: 0.8)
            let hrvMs = exp(4.0 - 0.12 * stress + random.normal(sd: 0.05))

            // Night ending on this day: bedtime the evening before, wake this morning.
            let asleepHours = min(9.2, max(4.6, 7.4 + random.normal(sd: 0.75) - (random.chance(0.08) ? 1.8 : 0)))
            shortNight = asleepHours < 6.2
            let wake = midnight.addingTimeInterval((6.6 + random.normal(sd: 0.4)) * 3600)
            let night = makeNight(wake: wake, asleepHours: asleepHours, random: &random)
            data.sleep.append(night)
            appendNightSignals(night, restingBPM: restingBPM, hrvMs: hrvMs, stress: stress, day: day, into: &data, random: &random)

            // Training plan by weekday (1 = Sunday).
            var plan: Plan?
            switch weekday {
            case 2, 5: plan = Plan(kind: .strength, startHour: 18.5, minutes: 55, effort: 0.45)
            case 3: plan = Plan(kind: .running, startHour: 7.5, minutes: 40, effort: 0.72)
            case 7: plan = Plan(kind: random.chance(0.5) ? .cycling : .running, startHour: 8.5, minutes: 75, effort: 0.68)
            default: plan = nil
            }
            if random.chance(0.15) { plan = nil }
            hardYesterday = (plan?.effort ?? 0) > 0.6

            let bedtime = midnight.addingTimeInterval((22.9 + random.normal(sd: 0.5)) * 3600)
            var workoutWindow: ClosedRange<Date>?
            if let plan {
                let start = midnight.addingTimeInterval(plan.startHour * 3600 + random.normal(sd: 600))
                let end = start.addingTimeInterval((plan.minutes + random.normal(sd: 5)) * 60)
                workoutWindow = start...end
                appendWorkout(plan, start: start, end: end, restingBPM: restingBPM, into: &data, random: &random)
            }
            appendDaytime(from: wake, to: bedtime, restingBPM: restingBPM, skipping: workoutWindow, into: &data, random: &random)
            appendActivity(midnight: midnight, plan: plan, into: &data, random: &random)

            if random.chance(0.06) {
                let napStart = midnight.addingTimeInterval(15 * 3600 + random.normal(sd: 1200))
                let napEnd = napStart.addingTimeInterval(random.uniform(18, 32) * 60)
                data.sleep.append(SleepSession(
                    id: makeID(&random),
                    start: napStart,
                    end: napEnd,
                    timeZoneID: timeZone.identifier,
                    isNap: true,
                    stages: [SleepStageInterval(start: napStart, end: napEnd, stage: .light)]
                ))
            }
            if weekday == 1 {
                fitness += random.normal(mean: 0.03, sd: 0.15)
                mass += random.normal(mean: -0.02, sd: 0.2)
                let morning = wake.addingTimeInterval(1800)
                data.vo2max.append(VO2MaxSample(timestamp: morning, mlPerKgMin: (fitness * 10).rounded() / 10))
                data.bodyMass.append(BodyMassSample(timestamp: morning, kilograms: (mass * 10).rounded() / 10))
            }
        }
        return trimmedToNow(data)
    }

    // MARK: Night

    private func makeNight(wake: Date, asleepHours: Double, random: inout SeededRandom) -> SleepSession {
        let latency = random.uniform(6, 22) * 60
        var stages: [SleepStageInterval] = []
        var remainingAsleep = asleepHours * 3600
        var segments: [(SleepStage, TimeInterval)] = [(.awake, latency)]
        var cycle = 0
        while remainingAsleep > 0 {
            // Deep sleep dominates early cycles, REM the late ones.
            let deep = max(0, 26 - Double(cycle) * 6 + random.normal(sd: 3)) * 60
            let rem = max(5, 8 + Double(cycle) * 6 + random.normal(sd: 3)) * 60
            let light = max(20, 44 + random.normal(sd: 6)) * 60
            for (stage, length) in [(SleepStage.light, light * 0.6), (.deep, deep), (.light, light * 0.4), (.rem, rem)] where length > 0 {
                let used = min(length, remainingAsleep)
                if used > 0 { segments.append((stage, used)) }
                remainingAsleep -= used
            }
            if remainingAsleep > 0, random.chance(0.45) {
                segments.append((.awake, random.uniform(1.5, 6) * 60))
            }
            cycle += 1
        }
        // Whole seconds throughout, so stage boundaries add up exactly to the session's start and end.
        segments = segments.map { ($0.0, max(1, $0.1.rounded())) }
        let wake = Date(timeIntervalSince1970: wake.timeIntervalSince1970.rounded())
        let total = segments.reduce(0) { $0 + $1.1 }
        var cursor = wake.addingTimeInterval(-total)
        let start = cursor
        for (stage, length) in segments {
            let end = cursor.addingTimeInterval(length)
            // Merge with the previous interval when the stage repeats.
            if let last = stages.last, last.stage == stage {
                stages[stages.count - 1].end = end
            } else {
                stages.append(SleepStageInterval(start: cursor, end: end, stage: stage))
            }
            cursor = end
        }
        return SleepSession(id: makeID(&random), start: start, end: wake, timeZoneID: timeZone.identifier, stages: stages)
    }

    // The signals a watch records overnight: heart rate every minute, HRV, breathing, oxygen,
    // wrist temperature and the resting heart rate it reports in the morning.
    private func appendNightSignals(
        _ night: SleepSession,
        restingBPM: Double,
        hrvMs: Double,
        stress: Double,
        day: LocalDay,
        into data: inout SampleDataSet,
        random: inout SeededRandom
    ) {
        let length = night.end.timeIntervalSince(night.start)
        var minute = 0.0
        while minute * 60 < length {
            let progress = minute * 60 / length
            // Falls through the first two thirds of the night, then drifts up towards waking.
            let shape = progress < 0.66 ? 7 * (1 - progress / 0.66) : 4 * (progress - 0.66) / 0.34
            let bpm = restingBPM + shape + random.normal(sd: 1.2)
            let instant = night.start.addingTimeInterval(minute * 60)
            data.heartRate.append(HeartRateSample(timestamp: instant, bpm: bpm.rounded(), context: .sleep))
            minute += 1
        }
        for fraction in [0.2, 0.45, 0.65, 0.85] {
            let instant = night.start.addingTimeInterval(length * fraction)
            let value = hrvMs * (1 + random.normal(sd: 0.08))
            data.hrv.append(HRVSample(timestamp: instant, valueMs: (value * 10).rounded() / 10, metric: .sdnn, context: .sleep))
            let breaths = 14.5 + 0.3 * stress + random.normal(sd: 0.35)
            let rounded = (breaths * 10).rounded() / 10
            data.respiratoryRate.append(RespiratoryRateSample(timestamp: instant, breathsPerMinute: rounded, context: .sleep))
        }
        for fraction in [0.3, 0.6, 0.9] {
            let percent = min(100, max(92, 96.6 + random.normal(sd: 0.8)))
            data.spo2.append(SpO2Sample(timestamp: night.start.addingTimeInterval(length * fraction), percent: percent.rounded()))
        }
        let temperature = 35.8 + 0.15 * stress + random.normal(sd: 0.1)
        data.wristTemperature.append(WristTemperatureSample(
            day: day,
            timestamp: night.end,
            celsius: (temperature * 100).rounded() / 100,
            kind: .absolute
        ))
        data.restingHeartRate.append(RestingHeartRate(day: day, timestamp: night.end, bpm: restingBPM.rounded(), method: .device))
    }

    // MARK: Day

    private func appendDaytime(
        from wake: Date,
        to bedtime: Date,
        restingBPM: Double,
        skipping workout: ClosedRange<Date>?,
        into data: inout SampleDataSet,
        random: inout SeededRandom
    ) {
        var instant = wake.addingTimeInterval(300)
        var walkMinutesLeft = 0.0
        while instant < bedtime {
            if let workout, workout.contains(instant) {
                instant = instant.addingTimeInterval(300)
                continue
            }
            if walkMinutesLeft <= 0, random.chance(0.025) { walkMinutesLeft = random.uniform(10, 30) }
            let moving = walkMinutesLeft > 0
            walkMinutesLeft -= 5
            // Sitting is about 9 bpm above the overnight low, which keeps most of the day under the
            // 10% heart-rate-reserve cut-off of the strain formula, as for a real desk day.
            let bpm = restingBPM + (moving ? 38 : 9) + random.normal(sd: moving ? 7 : 4)
            data.heartRate.append(HeartRateSample(timestamp: instant, bpm: max(40, bpm).rounded(), context: moving ? .active : .rest))
            instant = instant.addingTimeInterval(300)
        }
    }

    private func appendWorkout(
        _ plan: Plan,
        start: Date,
        end: Date,
        restingBPM: Double,
        into data: inout SampleDataSet,
        random: inout SeededRandom
    ) {
        let maxBPM = 188.0
        let minutes = Int(end.timeIntervalSince(start) / 60)
        var total = 0.0
        var peak = 0.0
        for minute in 0..<max(minutes, 1) {
            let progress = Double(minute) / Double(max(minutes, 1))
            let warm = min(1, progress / 0.12)
            // Strength work comes in sets with rests, so heart rate saw-tooths at a lower level.
            let wave = plan.kind.isStrength ? 0.12 * sin(Double(minute) / 1.3) : 0.03 * sin(Double(minute) / 4)
            let reserve = max(0.15, (plan.effort * warm + wave) + random.normal(sd: 0.03))
            let bpm = min(maxBPM, restingBPM + reserve * (maxBPM - restingBPM))
            total += bpm
            peak = max(peak, bpm)
            let instant = start.addingTimeInterval(Double(minute) * 60)
            data.heartRate.append(HeartRateSample(timestamp: instant, bpm: bpm.rounded(), context: .workout))
        }
        let average = total / Double(max(minutes, 1))
        let kilocalories = Double(minutes) * (plan.kind.isStrength ? 5.5 : 10.5) * (0.9 + random.unit() * 0.2)
        let distance: Double? = switch plan.kind {
        case .running: Double(minutes) * 60 * 2.9
        case .cycling: Double(minutes) * 60 * 6.8
        default: nil
        }
        data.workouts.append(Workout(
            id: makeID(&random),
            start: start,
            end: end,
            timeZoneID: timeZone.identifier,
            type: plan.kind,
            averageHeartRate: average.rounded(),
            maxHeartRate: peak.rounded(),
            kilocalories: kilocalories.rounded(),
            distanceMeters: distance?.rounded()
        ))
    }

    /// Hourly steps and active energy between 07:00 and 22:00.
    private func appendActivity(midnight: Date, plan: Plan?, into data: inout SampleDataSet, random: inout SeededRandom) {
        for hour in 7..<22 {
            let start = midnight.addingTimeInterval(Double(hour) * 3600)
            let end = start.addingTimeInterval(3600)
            var steps = max(0, random.normal(mean: 520, sd: 260))
            var energy = max(4, random.normal(mean: 32, sd: 12))
            if let plan, Int(plan.startHour) == hour {
                steps += plan.kind == .running ? Double(plan.minutes) * 160 : 300
                energy += Double(plan.minutes) * (plan.kind.isStrength ? 5.5 : 10.5)
            }
            data.steps.append(StepCountSample(start: start, end: end, count: steps.rounded()))
            data.activeEnergy.append(ActiveEnergySample(start: start, end: end, kilocalories: energy.rounded()))
        }
    }

    // MARK: Helpers

    /// Identifiers come from the seeded generator too, so two runs give equal data sets.
    private func makeID(_ random: inout SeededRandom) -> UUID {
        var bytes = (0..<16).map { _ in UInt8(truncatingIfNeeded: random.next()) }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// Nothing may lie in the future: drop what has not happened yet at `now`.
    private func trimmedToNow(_ data: SampleDataSet) -> SampleDataSet {
        var trimmed = data
        trimmed.heartRate = data.heartRate.filter { $0.timestamp <= now }.sorted { $0.timestamp < $1.timestamp }
        trimmed.hrv.removeAll { $0.timestamp > now }
        trimmed.restingHeartRate.removeAll { $0.timestamp > now }
        trimmed.respiratoryRate.removeAll { $0.timestamp > now }
        trimmed.spo2.removeAll { $0.timestamp > now }
        trimmed.wristTemperature.removeAll { $0.timestamp > now }
        trimmed.vo2max.removeAll { $0.timestamp > now }
        trimmed.bodyMass.removeAll { $0.timestamp > now }
        trimmed.steps.removeAll { $0.end > now }
        trimmed.activeEnergy.removeAll { $0.end > now }
        trimmed.sleep = data.sleep.filter { $0.end <= now }.sorted { $0.end < $1.end }
        trimmed.workouts.removeAll { $0.end > now }
        return trimmed
    }
}
