import Adapters
import CoreModels
import Foundation
import Scoring
import Storage

/// Everything computed for one physiological day, including the intermediate results the
/// "How this is calculated" sheets show.
public struct DayScore: Sendable {
    public let cycle: Cycle
    public let sourceID: UUID
    public let mainSleep: SleepSession
    public let hrv: NightlyHRVResult?
    public let restingHR: RestingHRResult?
    public let baselines: [BaselineMetric: BaselineEstimate]
    public let sleepNeed: SleepNeed
    public let recovery: RecoveryResult?
    public let zones: HeartRateZones
    public let cardio: CardioLoad
    /// TRIMP-equivalent of the day's strength sessions.
    public let muscularLoad: Double
    public let acwr: Double?
    /// Recommended strain for the day. Nil without a Recovery score.
    public let strainTarget: ClosedRange<Double>?
    /// The row stored in `daily_metrics`.
    public let metrics: DailyMetrics
}

/// Everything one pass over the history produces.
public struct ScoredHistory: Sendable {
    /// One entry per night with a main sleep, oldest first.
    public var days: [DayScore] = []
    /// Calendar days that have a workout but no recorded sleep (nothing worn at night, or
    /// workouts logged by hand without a wearable). They get day strain and nothing else.
    public var daysWithoutSleep: [DailySummary] = []
    /// Cardio load and strain of every workout.
    public var workoutScores: [(id: UUID, trimp: Double, strain: Double)] = []

    public init() {}
}

/// Turns stored samples into daily scores: one pass over the whole history, oldest day first, so
/// every baseline only ever sees earlier nights.
///
/// For each wake day: main sleep → nightly HRV, resting heart rate, breathing, blood oxygen and
/// temperature → baselines as of that morning → sleep need and performance → Recovery → zones →
/// cardio load of the cycle (wake to next wake) plus muscular load → day strain.
public struct DailyScorer: Sendable {
    public struct Summary: Hashable, Sendable {
        public let daysScored: Int
        public let lastDay: LocalDay?
        public let seconds: Double
    }

    /// Settings key holding the id of the source the user picked as primary recovery source.
    public static let primarySourceSettingKey = "primary_recovery_source"
    /// Settings key holding the profile id of the device the user says they wear ("whoop_hk",
    /// "apple_watch"). When set, Recovery comes from that device and heart rate for strain comes
    /// from that device alone: data another wearable left in Apple Health is not mixed in.
    public static let wornDeviceSettingKey = "worn_device"

    private let database: AppDatabase
    private let config: ScoringConfig
    private let registry: DeviceProfileRegistry

    public init(_ database: AppDatabase, config: ScoringConfig, registry: DeviceProfileRegistry = DeviceProfileRegistry()) {
        self.database = database
        self.config = config
        self.registry = registry
    }

    /// Scores the whole history and stores cycles, daily metrics, baselines and workout strain.
    @discardableResult
    public func rescore(now: Date) async throws -> Summary {
        try await rescoreKeepingDays(now: now).summary
    }

    /// `rescore`, also returning every scored day so a caller can keep them for the detail screens.
    public func rescoreKeepingDays(now: Date) async throws -> (summary: Summary, days: [DayScore]) {
        let clock = ContinuousClock()
        let started = clock.now
        let history = try await scoreHistory(now: now)
        var baselines: [Baseline] = []
        for day in history.days {
            for (metric, estimate) in day.baselines {
                baselines.append(Baseline(
                    metric: metric,
                    sourceID: day.sourceID,
                    hrvMetric: metric == .lnHRV ? day.hrv?.metric : nil,
                    windowDays: config.baseline.windowNights,
                    mean: estimate.center,
                    sd: estimate.sd,
                    sampleCount: estimate.nights,
                    asOf: day.cycle.wakeDay
                ))
            }
        }
        let summaries = (history.days.map { DailySummary(cycle: $0.cycle, metrics: $0.metrics) } + history.daysWithoutSleep)
            .sorted { $0.cycle.wakeDay < $1.cycle.wakeDay }
        try await DailyRepository(database).saveScored(summaries, baselines: baselines, replacingAll: true)
        try await WorkoutRepository(database).updateScores(history.workoutScores)
        let elapsed = clock.now - started
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return (Summary(daysScored: summaries.count, lastDay: summaries.last?.cycle.wakeDay, seconds: seconds), history.days)
    }

    /// The source Recovery is computed from: the user's choice, else the highest-priority source
    /// that has sleep and whose profile may drive Recovery.
    public func primarySource() async throws -> DataSource? {
        let sources = try await SourceRepository(database).all()
        if let chosen = try await ProfileRepository(database).setting(Self.primarySourceSettingKey),
           let source = sources.first(where: { $0.id.uuidString == chosen }) {
            return source
        }
        let sleep = SleepRepository(database)
        if let worn = try await ProfileRepository(database).setting(Self.wornDeviceSettingKey) {
            for source in sources where source.profileID == worn {
                if try await !sleep.sessions(endingFrom: .distantPast, to: .distantFuture, sourceID: source.id).isEmpty {
                    return source
                }
            }
        }
        for source in sources {
            let allowed = source.profileID.flatMap(registry.profile(id:))?.canBePrimaryRecoverySource ?? true
            guard allowed else { continue }
            if try await !sleep.sessions(endingFrom: .distantPast, to: .distantFuture, sourceID: source.id).isEmpty {
                return source
            }
        }
        return nil
    }

    /// Scores every day in memory without storing anything.
    public func scoreHistory(now: Date) async throws -> ScoredHistory {
        let source = try await primarySource()
        let data = try await load(source: source, now: now)
        return score(data, source: source, now: now)
    }

    // MARK: Loading

    private struct History: Sendable {
        var profile = UserProfile()
        var sleep: [SleepSession] = []
        /// Heart rate of the primary source: what the overnight signals are read from.
        var heartRate: [HeartRateSample] = []
        /// Heart rate of every source merged by priority: what strain is computed from.
        var mergedHeartRate: [HeartRateSample] = []
        var priority: [UUID: Int] = [:]
        var hrv: [HRVSample] = []
        var beats: [RRInterval] = []
        var deviceRHR: [LocalDay: Double] = [:]
        var respiratoryRate: [RespiratoryRateSample] = []
        var spo2: [SpO2Sample] = []
        var temperature: [LocalDay: Double] = [:]
        var steps: [Sourced<StepCountSample>] = []
        var energy: [Sourced<ActiveEnergySample>] = []
        var workouts: [Workout] = []
        /// Highest heart rate of any span, from `mergedHeartRate`.
        var peaks = HeartRatePeaks([])
    }

    /// Loads what scoring needs. Without a recovery source only the data every source can
    /// contribute is loaded: heart rate, steps, energy and workouts.
    private func load(source: DataSource?, now: Date) async throws -> History {
        let samples = SampleRepository(database)
        let all = Date.distantPast
        let end = now.addingTimeInterval(1)
        var history = History()
        history.profile = try await ProfileRepository(database).profile() ?? UserProfile()
        for stored in try await SourceRepository(database).all() {
            history.priority[stored.id] = stored.priority
        }
        // The primary recovery source always wins for heart rate, whatever its listed priority.
        if let source { history.priority[source.id] = Int.min }
        var everyHeartRate = try await samples.fetch(HeartRateSample.self, from: all, to: end)
        if let worn = try await ProfileRepository(database).setting(Self.wornDeviceSettingKey) {
            // Only the worn device's heart rate counts, from every source row that device appears as.
            let wornSources = Set(try await SourceRepository(database).all().filter { $0.profileID == worn }.map(\.id))
            if !wornSources.isEmpty { everyHeartRate.removeAll { !wornSources.contains($0.sourceID) } }
        }
        history.mergedHeartRate = SourceMerge.timeSeries(everyHeartRate, priority: history.priority) { $0.timestamp }
        history.peaks = HeartRatePeaks(history.mergedHeartRate)
        if let source {
            history.sleep = try await SleepRepository(database).sessions(endingFrom: all, to: end, sourceID: source.id).map(\.value)
            history.heartRate = everyHeartRate.filter { $0.sourceID == source.id }.map(\.value)
            history.hrv = try await samples.fetch(HRVSample.self, from: all, to: end, sourceID: source.id).map(\.value)
            history.beats = try await samples.fetch(RRInterval.self, from: all, to: end, sourceID: source.id).map(\.value)
            for value in try await samples.fetch(RestingHeartRate.self, from: all, to: end, sourceID: source.id).map(\.value)
            where value.method == .device {
                history.deviceRHR[value.day] = value.bpm
            }
            history.respiratoryRate = try await samples.fetch(RespiratoryRateSample.self, from: all, to: end, sourceID: source.id).map(\.value)
            history.spo2 = try await samples.fetch(SpO2Sample.self, from: all, to: end, sourceID: source.id).map(\.value)
            for value in try await samples.fetch(WristTemperatureSample.self, from: all, to: end, sourceID: source.id).map(\.value)
            where value.kind == .absolute {
                history.temperature[value.day] = value.celsius
            }
        }
        // Steps, energy and workouts can come from any source (the phone, manual logging).
        history.steps = try await samples.fetch(StepCountSample.self, from: all, to: end)
        history.energy = try await samples.fetch(ActiveEnergySample.self, from: all, to: end)
        history.workouts = try await WorkoutRepository(database).workouts(startingFrom: all, to: end).map(\.value)
        return history
    }

    // MARK: Scoring

    /// Longest a wake cycle runs when no next wake-up is recorded.
    private static let maxCycleSeconds: Double = 30 * 3600

    /// Values that accumulate from one day to the next.
    private struct Running {
        var nights: [BaselineMetric: [NightValue]] = [:]
        var hrvNights: [HRVMetric: [NightValue]] = [:]
        var sleepHistory: [SleepHistoryNight] = []
        var timings: [SleepTiming] = []
        var dailyStrain: [Double] = []
        /// Day strain of every scored date, with or without sleep: what the workload ratio reads.
        var strainByDay: [LocalDay: Double] = [:]
    }

    // One sequential pass on purpose: each step of a day feeds the next, and each day feeds the
    // following days. Splitting it would mean passing a dozen values between functions.
    // swiftlint:disable:next function_body_length
    private func score(_ data: History, source: DataSource?, now: Date) -> ScoredHistory {
        let profile = source?.profileID.flatMap(registry.profile(id:))
        // A source that has never shared HRV gets Lite whatever its profile says. Full mode
        // without HRV is for the occasional night a source that shares HRV misses.
        let sharesHRV = !data.hrv.isEmpty || !data.beats.isEmpty
        let mode = sharesHRV ? (profile?.recoveryMode ?? .full) : .lite
        let usesSparseHRV = profile?.usesSparseHRV ?? false

        let nights = source == nil ? [] : Self.nights(of: data.sleep)
        let naps = data.sleep.filter(\.isNap)
        var withoutSleep = Self.daysWithoutSleep(data.workouts, nights: nights, now: now)[...]
        let ownedByDaysWithoutSleep = Set(withoutSleep.flatMap(\.workouts).map(\.id))

        var running = Running()
        var history = ScoredHistory()
        var previousCycleEnd: Date?

        // Days without sleep before `nextWake`, in order, so later days see their strain.
        func scoreDaysWithoutSleep(before day: LocalDay?, nextWake: Date?) {
            while let entry = withoutSleep.first, day.map({ entry.day < $0 }) ?? true {
                withoutSleep.removeFirst()
                let scored = scoreDayWithoutSleep(
                    entry,
                    data: data,
                    now: now,
                    after: previousCycleEnd,
                    before: nextWake,
                    restHR: history.days.last?.zones.restHR
                )
                history.workoutScores += scored.workouts
                if let summary = scored.summary {
                    history.daysWithoutSleep.append(summary)
                    running.strainByDay[entry.day] = summary.metrics.dayStrain
                    previousCycleEnd = summary.cycle.end ?? now
                }
            }
        }

        for (index, night) in nights.enumerated() {
            guard let source else { break }
            let sleep = night.sleep
            let wake = sleep.end
            scoreDaysWithoutSleep(before: night.day, nextWake: wake)
            let nextWake = index + 1 < nights.count ? nights[index + 1].sleep.end : nil
            // A missing night must not stretch one cycle over several days.
            var cycleEnd = min(nextWake ?? now, wake.addingTimeInterval(Self.maxCycleSeconds), now)
            // A following day without sleep that has a workout owns everything from its midnight.
            let cutAtMidnight = withoutSleep.first?.midnight.flatMap { $0 > wake && $0 < cycleEnd ? $0 : nil }
            if let cutAtMidnight { cycleEnd = cutAtMidnight }
            let previousWake = index > 0 ? nights[index - 1].sleep.end : sleep.start.addingTimeInterval(-16 * 3600)

            // Overnight signals.
            let nightHR = Self.slice(data.heartRate, from: sleep.start, to: sleep.end.addingTimeInterval(1)) { $0.timestamp }
            let morning = config.nightlyHRV.morningWindowHours * 3600
            let hrv = NightlyHRV.compute(
                sleep: sleep,
                beats: Array(Self.slice(data.beats, from: sleep.start, to: sleep.end.addingTimeInterval(1)) { $0.timestamp }),
                samples: Array(Self.slice(
                    data.hrv,
                    from: sleep.start.addingTimeInterval(-morning),
                    to: sleep.end.addingTimeInterval(morning)
                ) { $0.timestamp }),
                config: config
            )
            let resting = RestingHR.compute(sleep: sleep, heartRate: Array(nightHR), deviceValue: data.deviceRHR[night.day], config: config)
            let breathing = Self.mean(
                Self.slice(data.respiratoryRate, from: sleep.start, to: sleep.end.addingTimeInterval(1)) { $0.timestamp }.map(\.breathsPerMinute)
            )
            let oxygen = Self.mean(Self.slice(data.spo2, from: sleep.start, to: sleep.end.addingTimeInterval(1)) { $0.timestamp }.map(\.percent))
            let temperature = data.temperature[night.day]

            // Baselines as of this morning: earlier nights only.
            var baselines: [BaselineMetric: BaselineEstimate] = [:]
            func baseline(_ metric: BaselineMetric, _ values: [NightValue]?) -> BaselineEstimate? {
                let estimate = Baselines.estimate(values ?? [], metric: metric, asOf: night.day, config: config)
                baselines[metric] = estimate
                return estimate
            }
            func reading(_ value: Double?, _ metric: BaselineMetric, _ values: [NightValue]?) -> MetricReading? {
                guard let value, let estimate = baseline(metric, values) else { return nil }
                return MetricReading(value: value, baseline: estimate)
            }
            let hrvReading = hrv.flatMap { reading($0.lnValue, .lnHRV, running.hrvNights[$0.metric]) }
            let restingReading = reading(resting?.bpm, .restingHeartRate, running.nights[.restingHeartRate])
            let breathingReading = reading(breathing, .respiratoryRate, running.nights[.respiratoryRate])
            let temperatureReading = reading(temperature, .wristTemperature, running.nights[.wristTemperature])
            let oxygenReading = reading(oxygen, .spo2, running.nights[.spo2])

            // Sleep.
            let napSeconds = naps.filter { $0.end > previousWake && $0.end <= sleep.start }.reduce(0) { $0 + $1.asleepSeconds }
            let need = SleepScoring.need(
                history: running.sleepHistory,
                dayStrain: running.dailyStrain.last,
                napSeconds: napSeconds,
                overrideSeconds: data.profile.sleepBaselineOverrideSeconds,
                config: config
            )
            let asleep = sleep.asleepSeconds
            let performance = SleepScoring.performance(asleepSeconds: asleep, needSeconds: need.total)
            let timing = SleepTiming(sleep)
            let consistency = SleepScoring.consistency(tonight: timing, previous: running.timings, config: config)
            let debt = SleepScoring.debt(history: running.sleepHistory, config: config)

            // Recovery.
            let recovery = Recovery.score(
                RecoveryInputs(
                    lnHRV: hrvReading,
                    hrvIsLowConfidence: hrv?.isLowConfidence ?? false,
                    restingHR: restingReading,
                    sleepPerformance: performance,
                    respiratoryRate: breathingReading,
                    temperature: temperatureReading,
                    spo2: oxygenReading
                ),
                mode: mode,
                usesSparseHRV: usesSparseHRV,
                config: config
            )

            // Zones, then the load of the cycle that starts with this wake-up. The resting value
            // is the baseline even on a night without its own resting heart rate.
            let restBaseline = restingReading?.baseline
                ?? Baselines.estimate(running.nights[.restingHeartRate] ?? [], metric: .restingHeartRate, asOf: night.day, config: config)
            let zones = HeartRateZones(
                profile: data.profile,
                age: data.profile.age(on: night.day),
                observedMax: data.peaks.max(from: wake.addingTimeInterval(-Double(config.zones.observedMaxDays) * 86_400), to: wake),
                baselineRestHR: restBaseline?.center ?? resting?.bpm,
                config: config
            )
            let cycleHR = Self.slice(data.mergedHeartRate, from: wake, to: cycleEnd) { $0.timestamp }
            let cardio = Cardio.load(Array(cycleHR), from: wake, to: cycleEnd, zones: zones, sex: data.profile.sexForFormulas, config: config)
            var muscular = 0.0
            for workout in data.workouts
            where workout.start >= wake && workout.start < cycleEnd && !ownedByDaysWithoutSleep.contains(workout.id) {
                let load = workoutLoad(workout, zones: zones, data: data)
                muscular += load.muscular
                history.workoutScores.append((workout.id, load.trimp, Strain.score(load: load.trimp + load.muscular, config: config)))
            }
            let dayStrain = Strain.score(load: cardio.trimp + muscular, config: config)
            let acwr = StrainTarget.acwr(strainByDay: running.strainByDay, before: night.day, config: config)
            let target = recovery.map { StrainTarget.range(for: $0.band, acwr: acwr, config: config) }

            // The stored row.
            let end = cutAtMidnight ?? nextWake.map { min($0, cycleEnd) }
            let cycle = Cycle(start: wake, end: end, wakeDay: night.day, timeZoneID: sleep.timeZoneID)
            var metrics = DailyMetrics(cycleID: cycle.id, computedAt: now, algoVersion: config.algoVersion)
            metrics.hrvMs = hrv?.valueMs
            metrics.hrvMetric = hrv?.metric
            metrics.restingHeartRate = resting?.bpm
            metrics.respiratoryRate = breathing
            metrics.spo2Percent = oxygen
            metrics.temperatureDeltaCelsius = temperatureReading.map { $0.value - $0.baseline.center }
            metrics.sleepNeedSeconds = need.total
            metrics.sleepActualSeconds = asleep
            metrics.sleepPerformance = performance
            metrics.sleepConsistency = consistency
            metrics.sleepDebtSeconds = debt
            metrics.recovery = recovery?.score
            metrics.recoveryMode = recovery?.mode
            metrics.dayStrain = dayStrain
            metrics.cardioLoad = cardio.trimp
            metrics.muscularLoad = muscular
            // The primary source's listed priority applies here: a phone may be the better step counter.
            var listed = data.priority
            listed[source.id] = source.priority
            metrics.kilocalories = SourceMerge.total(
                Self.slice(data.energy, from: wake, to: cycleEnd) { $0.value.start },
                priority: listed
            ) { $0.kilocalories }
            metrics.steps = SourceMerge.total(Self.slice(data.steps, from: wake, to: cycleEnd) { $0.value.start }, priority: listed) { $0.count }
            metrics.sourceProfileID = source.profileID

            history.days.append(DayScore(
                cycle: cycle,
                sourceID: source.id,
                mainSleep: sleep,
                hrv: hrv,
                restingHR: resting,
                baselines: baselines.compactMapValues { $0 },
                sleepNeed: need,
                recovery: recovery,
                zones: zones,
                cardio: cardio,
                muscularLoad: muscular,
                acwr: acwr,
                strainTarget: target,
                metrics: metrics
            ))
            previousCycleEnd = cycleEnd

            // Today's values join the history only now, after everything used the earlier nights.
            func remember(_ value: Double?, _ metric: BaselineMetric) {
                if let value { running.nights[metric, default: []].append(NightValue(day: night.day, value: value)) }
            }
            if let hrv { running.hrvNights[hrv.metric, default: []].append(NightValue(day: night.day, value: hrv.lnValue)) }
            remember(resting?.bpm, .restingHeartRate)
            remember(breathing, .respiratoryRate)
            remember(temperature, .wristTemperature)
            remember(oxygen, .spo2)
            // Shortfall is measured against the need before its debt adjustment. Measuring it against
            // the debt-inflated need would feed on itself and push every short sleeper to the cap.
            running.sleepHistory.append(SleepHistoryNight(
                asleepSeconds: asleep,
                needSeconds: need.total - need.debtAdjustment,
                precedingDayStrain: running.dailyStrain.last
            ))
            running.timings.append(timing)
            running.dailyStrain.append(dayStrain)
            running.strainByDay[night.day] = dayStrain
        }
        scoreDaysWithoutSleep(before: nil, nextWake: nil)
        scoreStrayWorkouts(into: &history, data: data)
        return history
    }

    /// Cardio load of a workout's own minutes and, for strength, its muscular load in the same
    /// units: from the logged sets when there are any, else estimated from time and heart rate.
    private func workoutLoad(_ workout: Workout, zones: HeartRateZones, data: History) -> (trimp: Double, muscular: Double) {
        let heartRate = Self.slice(data.mergedHeartRate, from: workout.start, to: workout.end) { $0.timestamp }
        let cardio = Cardio.load(Array(heartRate), from: workout.start, to: workout.end, zones: zones, sex: data.profile.sexForFormulas, config: config)
        guard workout.type.isStrength else { return (cardio.trimp, 0) }
        if let normalised = workout.muscularLoad {
            return (cardio.trimp, MuscularLoad.trimpEquivalent(normalisedLoad: normalised, config: config.strength))
        }
        // WHOOP's workouts in Apple Health carry no average heart rate: use the samples recorded
        // during the workout. With no samples either, there is nothing to estimate from.
        let average = workout.averageHeartRate ?? Self.mean(heartRate.map(\.bpm))
        let reserve = average.map(zones.reserveFraction) ?? 0
        let estimate = MuscularLoad.estimatedTrimpEquivalent(durationMinutes: workout.durationSeconds / 60, averageHRReserve: reserve, config: config.strength)
        return (cardio.trimp, estimate)
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Elements of a time-sorted array with `from <= time < to`, found by binary search.
    private static func slice<Element>(_ sorted: [Element], from: Date, to: Date, time: (Element) -> Date) -> ArraySlice<Element> {
        func lowerBound(_ instant: Date) -> Int {
            var low = 0
            var high = sorted.count
            while low < high {
                let middle = (low + high) / 2
                if time(sorted[middle]) < instant { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let start = lowerBound(from)
        let end = max(start, lowerBound(to))
        return sorted[start..<end]
    }
}

// MARK: Days without sleep

extension DailyScorer {
    /// A calendar day with workouts and no main sleep. It gets its own row, midnight to midnight
    /// in its first workout's time zone (decision A24).
    private struct DayWithoutSleep {
        let day: LocalDay
        let workouts: [Workout]

        var timeZoneID: String { workouts.first?.timeZoneID ?? "UTC" }
        var midnight: Date? { day.start(in: TimeZone(identifier: timeZoneID) ?? .gmt) }
    }

    /// Main sleep per wake day, oldest first.
    private static func nights(of sleep: [SleepSession]) -> [(day: LocalDay, sleep: SleepSession)] {
        var byDay: [LocalDay: [SleepSession]] = [:]
        for session in sleep {
            let zone = TimeZone(identifier: session.timeZoneID) ?? .gmt
            byDay[LocalDay(date: session.end, timeZone: zone), default: []].append(session)
        }
        return byDay.keys.sorted().compactMap { day in
            SleepScoring.mainSleep(of: byDay[day] ?? []).map { (day, $0) }
        }
    }

    /// Calendar days with a workout and no main sleep, oldest first. A workout after the last
    /// wake-up stays with that wake's cycle while the cycle is open: the night that would end it
    /// may not have happened yet.
    private static func daysWithoutSleep(_ workouts: [Workout], nights: [(day: LocalDay, sleep: SleepSession)], now: Date) -> [DayWithoutSleep] {
        let wakeDays = Set(nights.map(\.day))
        let openSince = nights.last.map(\.sleep.end).flatMap { now < $0.addingTimeInterval(maxCycleSeconds) ? $0 : nil }
        var byDay: [LocalDay: [Workout]] = [:]
        for workout in workouts where openSince.map({ workout.start < $0 }) ?? true {
            let day = LocalDay(date: workout.start, timeZone: TimeZone(identifier: workout.timeZoneID) ?? .gmt)
            if !wakeDays.contains(day) { byDay[day, default: []].append(workout) }
        }
        return byDay.keys.sorted().map { DayWithoutSleep(day: $0, workouts: byDay[$0] ?? []) }
    }

    /// One calendar day with workouts and no main sleep: nothing was worn at night, or the user
    /// logs by hand without a wearable. It gets day strain from its heart rate and its workouts,
    /// and no Recovery or sleep. Its heart rate is read from midnight to midnight, after the
    /// previous cycle ends and before the next wake-up, so no minute counts for two rows.
    private func scoreDayWithoutSleep(
        _ entry: DayWithoutSleep,
        data: History,
        now: Date,
        after previousEnd: Date?,
        before nextWake: Date?,
        restHR: Double?
    ) -> (summary: DailySummary?, workouts: [(id: UUID, trimp: Double, strain: Double)]) {
        let zone = TimeZone(identifier: entry.timeZoneID) ?? .gmt
        guard let midnight = entry.midnight, let nextMidnight = entry.day.adding(days: 1).start(in: zone) else { return (nil, []) }
        let zones = zonesWithoutSleep(on: entry.day, midnight: midnight, data: data, restHR: restHR)
        var muscular = 0.0
        var workouts: [(id: UUID, trimp: Double, strain: Double)] = []
        for workout in entry.workouts {
            let load = workoutLoad(workout, zones: zones, data: data)
            muscular += load.muscular
            workouts.append((workout.id, load.trimp, Strain.score(load: load.trimp + load.muscular, config: config)))
        }
        let start = max(midnight, previousEnd ?? midnight)
        let dayEnd = min(nextMidnight, nextWake ?? nextMidnight)
        let end = min(dayEnd, now)
        guard end > start else { return (nil, workouts) }

        let heartRate = Self.slice(data.mergedHeartRate, from: start, to: end) { $0.timestamp }
        let cardio = Cardio.load(Array(heartRate), from: start, to: end, zones: zones, sex: data.profile.sexForFormulas, config: config)
        let cycle = Cycle(start: start, end: now < dayEnd ? nil : end, wakeDay: entry.day, timeZoneID: entry.timeZoneID)
        var metrics = DailyMetrics(cycleID: cycle.id, computedAt: now, algoVersion: config.algoVersion)
        metrics.dayStrain = Strain.score(load: cardio.trimp + muscular, config: config)
        metrics.cardioLoad = cardio.trimp
        metrics.muscularLoad = muscular
        let energy = Self.slice(data.energy, from: start, to: end) { $0.value.start }
        let steps = Self.slice(data.steps, from: start, to: end) { $0.value.start }
        metrics.kilocalories = SourceMerge.total(energy, priority: data.priority) { $0.kilocalories }
        metrics.steps = SourceMerge.total(steps, priority: data.priority) { $0.count }
        return (DailySummary(cycle: cycle, metrics: metrics), workouts)
    }

    /// A workout on a wake day that no cycle covers (before the first recorded wake-up, say) gets
    /// its own strain; its day keeps the row its night gives it.
    private func scoreStrayWorkouts(into history: inout ScoredHistory, data: History) {
        let scored = Set(history.workoutScores.map(\.id))
        for workout in data.workouts where !scored.contains(workout.id) {
            let zone = TimeZone(identifier: workout.timeZoneID) ?? .gmt
            let day = LocalDay(date: workout.start, timeZone: zone)
            guard let midnight = day.start(in: zone) else { continue }
            let restHR = history.days.last { $0.cycle.wakeDay < day }?.zones.restHR
            let load = workoutLoad(workout, zones: zonesWithoutSleep(on: day, midnight: midnight, data: data, restHR: restHR), data: data)
            history.workoutScores.append((workout.id, load.trimp, Strain.score(load: load.trimp + load.muscular, config: config)))
        }
    }

    /// Zones of a day without its own night: the maximum seen before its midnight and the resting
    /// value of the latest earlier night.
    private func zonesWithoutSleep(on day: LocalDay, midnight: Date, data: History, restHR: Double?) -> HeartRateZones {
        HeartRateZones(
            profile: data.profile,
            age: data.profile.age(on: day),
            observedMax: data.peaks.max(from: midnight.addingTimeInterval(-Double(config.zones.observedMaxDays) * 86_400), to: midnight),
            baselineRestHR: restHR,
            config: config
        )
    }
}
