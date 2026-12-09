import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing

@Suite struct DailyScorerReviewTests {
    // 2026-12-07 07:00 UTC.
    private let wake = Date(timeIntervalSince1970: 1_796_626_800)

    private func saveSleep(endingAt wake: Date, in database: AppDatabase, sourceID: UUID) async throws {
        let start = wake.addingTimeInterval(-8 * 3600)
        let stage = SleepStageInterval(start: start, end: wake, stage: .asleepUnspecified)
        let sleep = SleepSession(start: start, end: wake, timeZoneID: "UTC", stages: [stage])
        try await SleepRepository(database).save(sleep, sourceID: sourceID)
    }

    @Test func denseProfileThatSharesNoHRVGetsLite() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(5 * 86_400)
        let origin = RecordOrigin(kind: .healthkit)
        let source = try await SourceRepository(database).resolve(origin: origin, profileID: "apple_watch", priority: 0, now: now)
        var deviceRHR: [RestingHeartRate] = []
        for day in 0..<5 {
            let nightEnd = wake.addingTimeInterval(Double(day) * 86_400)
            try await saveSleep(endingAt: nightEnd, in: database, sourceID: source.id)
            deviceRHR.append(RestingHeartRate(day: LocalDay(date: nightEnd, timeZone: .gmt), timestamp: nightEnd, bpm: 60, method: .device))
        }
        try await SampleRepository(database).insert(deviceRHR, sourceID: source.id)
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        let recovery = try #require(history.days.last?.recovery)
        #expect(recovery.mode == .lite)
    }

    @Test func workoutsOnTheMissingWakeDateBelongToThatDaysStrain() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(49 * 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        try await saveSleep(endingAt: wake, in: database, sourceID: source.id)
        try await saveSleep(endingAt: wake.addingTimeInterval(48 * 3600), in: database, sourceID: source.id)
        for hoursAfterWake in [27.0, 32] {
            let start = wake.addingTimeInterval(hoursAfterWake * 3600)
            let workout = Workout(start: start, end: start.addingTimeInterval(1800), timeZoneID: "UTC", type: .strength, muscularLoad: 1)
            try await WorkoutRepository(database).save(workout, sourceID: source.id)
        }
        // One qualifying heart-rate minute on the missing date, before the 30-hour cycle cap.
        let minute = HeartRateSample(timestamp: wake.addingTimeInterval(26 * 3600), bpm: 150)
        try await SampleRepository(database).insert([minute], sourceID: source.id)
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        let prior = try #require(history.days.first)
        let missing = try #require(history.daysWithoutSleep.first)
        let oneSession = MuscularLoad.trimpEquivalent(normalisedLoad: 1, config: config.strength)
        #expect([prior.muscularLoad, missing.metrics.muscularLoad] == [0, 2 * oneSession])
        // The minute counts once: for the missing date, not for the cycle before it.
        #expect(prior.cardio.trimp == 0)
        #expect((missing.metrics.cardioLoad ?? 0) > 0)
        #expect(prior.cycle.end == missing.cycle.start)
        #expect(history.workoutScores.count == 2)
    }

    @Test func aNightWithoutRestingHeartRateUsesTheRestingBaselineForZones() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(4 * 86_400 + 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        var deviceRHR: [RestingHeartRate] = []
        for day in 0..<5 {
            let nightEnd = wake.addingTimeInterval(Double(day) * 86_400)
            try await saveSleep(endingAt: nightEnd, in: database, sourceID: source.id)
            if day < 4 {
                deviceRHR.append(RestingHeartRate(day: LocalDay(date: nightEnd, timeZone: .gmt), timestamp: nightEnd, bpm: 52, method: .device))
            }
        }
        try await SampleRepository(database).insert(deviceRHR, sourceID: source.id)
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        let last = try #require(history.days.last)
        #expect(last.restingHR == nil)
        #expect(last.zones.restHR == 52)
    }

    @Test func aReloadTellsEstimatedMuscularLoadFromLoggedSets() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(6 * 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        let start = wake.addingTimeInterval(3600)
        let estimated = Workout(start: start, end: start.addingTimeInterval(1800), timeZoneID: "UTC", type: .strength)
        let logged = Workout(start: start.addingTimeInterval(7200), end: start.addingTimeInterval(9000), timeZoneID: "UTC", type: .strength, muscularLoad: 1)
        try await WorkoutRepository(database).save(estimated, sourceID: source.id)
        try await WorkoutRepository(database).save(logged, sourceID: source.id)
        let samples = (0..<30).map { minute in HeartRateSample(timestamp: start.addingTimeInterval(Double(minute) * 60), bpm: 125) }
        try await SampleRepository(database).insert(samples, sourceID: source.id)
        try await DailyScorer(database, config: config).rescore(now: now)
        let reloadedEstimate = try #require(try await WorkoutRepository(database).workout(id: estimated.id)?.value)
        let reloadedLogged = try #require(try await WorkoutRepository(database).workout(id: logged.id)?.value)
        // Logged sets keep their normalised load; an estimate is stored as strain only.
        #expect(reloadedEstimate.muscularLoad == nil && (reloadedEstimate.strain ?? 0) > 0)
        #expect(reloadedLogged.muscularLoad == 1 && (reloadedLogged.strain ?? 0) > 0)
    }

    /// Nights every day except one in the last week, which has only a hard workout. No heart rate,
    /// so the workout day is the only load in the window.
    @Test func theWorkloadRatioCountsAWorkoutOnlyDayAndTodayAgrees() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(28 * 86_400 + 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        let workoutDay = 24
        var deviceRHR: [RestingHeartRate] = []
        for day in 0...28 where day != workoutDay {
            let nightEnd = wake.addingTimeInterval(Double(day) * 86_400)
            try await saveSleep(endingAt: nightEnd, in: database, sourceID: source.id)
            deviceRHR.append(RestingHeartRate(day: LocalDay(date: nightEnd, timeZone: .gmt), timestamp: nightEnd, bpm: 60, method: .device))
        }
        try await SampleRepository(database).insert(deviceRHR, sourceID: source.id)
        let start = wake.addingTimeInterval(Double(workoutDay) * 86_400 + 4 * 3600)
        let hard = Workout(start: start, end: start.addingTimeInterval(5400), timeZoneID: "UTC", type: .strength, muscularLoad: 3)
        try await WorkoutRepository(database).save(hard, sourceID: source.id)

        let scorer = DailyScorer(database, config: config)
        let history = try await scorer.scoreHistory(now: now)
        let workoutOnly = try #require(history.daysWithoutSleep.first)
        #expect(workoutOnly.cycle.wakeDay == LocalDay(date: start, timeZone: .gmt))
        let last = try #require(history.days.last)
        // 28 dated days, all zero but one: acute = S, chronic = S × 7 ÷ 28, so the ratio is 4.
        let ratio = try #require(last.acwr)
        #expect(abs(ratio - 4) < 1e-9)

        try await scorer.rescore(now: now)
        let stored = try await DailyRepository(database).summaries(from: last.cycle.wakeDay.adding(days: -60), to: last.cycle.wakeDay.adding(days: -1))
        let byDay = Dictionary(stored.compactMap { row in row.metrics.dayStrain.map { (row.cycle.wakeDay, $0) } }, uniquingKeysWith: { first, _ in first })
        let fromRows = StrainTarget.acwr(strainByDay: byDay, before: last.cycle.wakeDay, config: config)
        #expect(fromRows == last.acwr)
        let band = try #require(last.recovery?.band)
        #expect(last.strainTarget == StrainTarget.range(for: band, acwr: fromRows, config: config))
    }

    /// A week with no rows at all: the acute window is those seven dates, not the seven latest rows.
    @Test func theWorkloadRatioDoesNotCloseUpAGapInTheDates() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(28 * 86_400 + 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        for day in Array(0...20) + [28] {
            let nightEnd = wake.addingTimeInterval(Double(day) * 86_400)
            try await saveSleep(endingAt: nightEnd, in: database, sourceID: source.id)
            let start = nightEnd.addingTimeInterval(2 * 3600)
            let workout = Workout(start: start, end: start.addingTimeInterval(3600), timeZoneID: "UTC", type: .strength, muscularLoad: 1)
            try await WorkoutRepository(database).save(workout, sourceID: source.id)
        }
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        #expect(history.daysWithoutSleep.isEmpty)
        let last = try #require(history.days.last)
        // Days 21 to 27 have no load, so the acute week is empty.
        #expect(last.acwr == 0)
    }

    @Test func firstWakeUsesRecentObservedHRFromBeforeTheFirstSleep() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        try await saveSleep(endingAt: wake, in: database, sourceID: source.id)
        let sample = HeartRateSample(timestamp: wake.addingTimeInterval(-2 * 86_400), bpm: 185)
        try await SampleRepository(database).insert([sample], sourceID: source.id)
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        let zones = try #require(history.days.first?.zones)
        #expect(zones.maxSource == .observed && zones.maxHR == 185)
    }

    @Test func unloggedStrengthUsesHeartRateSamplesWhenWorkoutAverageIsMissing() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let now = wake.addingTimeInterval(3 * 3600)
        let source = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now)
        let start = wake.addingTimeInterval(3600)
        let workout = Workout(start: start, end: start.addingTimeInterval(1800), timeZoneID: "UTC", type: .strength)
        try await WorkoutRepository(database).save(workout, sourceID: source.id)
        let samples = (0..<30).map { minute in HeartRateSample(timestamp: start.addingTimeInterval(Double(minute) * 60), bpm: 125) }
        try await SampleRepository(database).insert(samples, sourceID: source.id)
        let history = try await DailyScorer(database, config: config).scoreHistory(now: now)
        let metrics = try #require(history.daysWithoutSleep.first?.metrics)
        // Default rest/max are 60/190. At 125 bpm, reserve is 0.5 for all 30 minutes.
        #expect(metrics.muscularLoad == 9)
    }
}
