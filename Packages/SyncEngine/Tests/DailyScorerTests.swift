import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing

@Suite struct DailyScorerTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt

    private func seeded(days: Int = 120, dropHRV: Bool = false) async throws -> (AppDatabase, DailyScorer) {
        let database = try AppDatabase.inMemory()
        var data = SampleDataAdapter(days: days, endingAt: Self.now, timeZone: Self.zone).dataSet
        if dropHRV { data.hrv = [] }
        try await SampleDataSeeder(database).seed(data, now: Self.now)
        return (database, DailyScorer(database, config: try ScoringConfig.bundled()))
    }

    private func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    @Test func everyWakeDayGetsOneCycleAndCyclesJoinUp() async throws {
        let (_, scorer) = try await seeded()
        let days = try await scorer.scoreHistory(now: Self.now).days
        #expect(days.count == 120)
        #expect(Set(days.map(\.cycle.wakeDay)).count == 120)
        for (earlier, later) in zip(days, days.dropFirst()) {
            #expect(earlier.cycle.end == later.cycle.start)
            #expect(earlier.cycle.wakeDay < later.cycle.wakeDay)
        }
        #expect(days.last?.cycle.end == nil)
        #expect(days.allSatisfy { $0.metrics.algoVersion == "0.6.0" && $0.metrics.sourceProfileID == "sample" })
    }

    @Test func recoveryStartsAfterFourNightsAndIsCalibratingUntilFourteen() async throws {
        let (_, scorer) = try await seeded()
        let days = try await scorer.scoreHistory(now: Self.now).days
        #expect(days.prefix(4).allSatisfy { $0.recovery == nil && $0.strainTarget == nil })
        #expect(days.dropFirst(4).allSatisfy { $0.recovery != nil })
        #expect(days.dropFirst(4).prefix(10).allSatisfy { $0.recovery?.isCalibrating == true && $0.recovery?.confidence == .low })
        #expect(days.dropFirst(14).allSatisfy { $0.recovery?.isCalibrating == false && $0.recovery?.confidence == .high })
        #expect(days.dropFirst(4).allSatisfy { $0.recovery?.mode == .full })
    }

    @Test func scoresAreInRangeAndVaryLikeARealHistory() async throws {
        let (_, scorer) = try await seeded()
        let days = try await scorer.scoreHistory(now: Self.now).days
        let recovery = days.compactMap { $0.recovery.map { Double($0.score) } }
        #expect(recovery.allSatisfy { (0...100).contains($0) })
        #expect((40...70).contains(mean(recovery)), "mean recovery \(mean(recovery))")
        #expect(Set(days.compactMap { $0.recovery?.band }).count == 3)

        let strain = days.compactMap(\.metrics.dayStrain)
        #expect(strain.allSatisfy { (0...21).contains($0) })
        let training = days.filter { $0.muscularLoad > 0 || $0.cardio.minutesInZone[2...].reduce(0, +) > 20 }.compactMap(\.metrics.dayStrain)
        let rest = days.filter { $0.muscularLoad == 0 && $0.cardio.minutesInZone[2...].reduce(0, +) <= 20 }.compactMap(\.metrics.dayStrain)
        #expect(mean(training) > mean(rest) + 2, "training \(mean(training)) vs rest \(mean(rest))")
        #expect((4...10).contains(mean(rest)), "rest-day strain \(mean(rest))")

        #expect(days.allSatisfy { (0.4...1).contains($0.metrics.sleepPerformance ?? -1) })
        #expect(days.allSatisfy { (6 * 3600...10 * 3600).contains($0.metrics.sleepNeedSeconds ?? 0) })
        #expect(days.dropFirst().allSatisfy { (0...1).contains($0.metrics.sleepConsistency ?? -1) })
        #expect(days.allSatisfy { ($0.metrics.steps ?? 0) > 1000 && ($0.metrics.kilocalories ?? 0) > 100 })
    }

    @Test func aBadNightShowsUpInThatMorningsRecovery() async throws {
        let (_, scorer) = try await seeded()
        let days = Array(try await scorer.scoreHistory(now: Self.now).days.dropFirst(14))
        // Nights with clearly low HRV and high resting heart rate against their own baselines.
        let rough = days.filter { day in
            guard let hrv = day.recovery?.contributions.first(where: { $0.name == "hrv" }),
                  let rhr = day.recovery?.contributions.first(where: { $0.name == "rhr" }) else { return false }
            return hrv.zScore < -1 && rhr.zScore > 1
        }
        let good = days.filter { day in
            guard let hrv = day.recovery?.contributions.first(where: { $0.name == "hrv" }),
                  let rhr = day.recovery?.contributions.first(where: { $0.name == "rhr" }) else { return false }
            return hrv.zScore > 1 && rhr.zScore < -1
        }
        #expect(rough.count >= 3)
        #expect(good.count >= 3)
        #expect(rough.allSatisfy { ($0.recovery?.score ?? 100) < 34 })
        #expect(good.allSatisfy { ($0.recovery?.score ?? 0) >= 67 })
    }

    @Test func strengthSessionsAddMuscularLoadAndWorkoutsGetTheirOwnStrain() async throws {
        let (database, scorer) = try await seeded(days: 30)
        try await scorer.rescore(now: Self.now)
        let workouts = try await WorkoutRepository(database).workouts(startingFrom: .distantPast, to: Self.now).map(\.value)
        #expect(!workouts.isEmpty)
        #expect(workouts.allSatisfy { ($0.strain ?? -1) > 0 && ($0.trimp ?? -1) > 0 })
        let runs = workouts.filter { $0.type == .running }.compactMap(\.strain)
        #expect(runs.allSatisfy { (8...17).contains($0) }, "run strain \(runs)")

        let days = try await scorer.scoreHistory(now: Self.now).days
        let strengthDays = days.filter { day in
            workouts.contains { $0.type == .strength && $0.start >= day.cycle.start && $0.start < (day.cycle.end ?? Self.now) }
        }
        #expect(!strengthDays.isEmpty)
        #expect(strengthDays.allSatisfy { $0.muscularLoad > 0 })
    }

    @Test func aSourceWithoutHRVGetsRecoveryLite() async throws {
        let database = try AppDatabase.inMemory()
        var data = SampleDataAdapter(days: 30, endingAt: Self.now, timeZone: Self.zone).dataSet
        data.hrv = []
        // Store it as a WHOOP-via-Health source: that profile shares no HRV.
        let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
        let source = try await SourceRepository(database).resolve(origin: band, profileID: "whoop_hk", priority: 0, now: Self.now)
        let samples = SampleRepository(database)
        try await samples.insert(data.heartRate, sourceID: source.id)
        try await samples.insert(data.restingHeartRate, sourceID: source.id)
        try await samples.insert(data.respiratoryRate, sourceID: source.id)
        let first = try #require(data.sleep.first?.start)
        try await SleepRepository(database).replaceSessions(overlapping: first...Self.now, sourceID: source.id, with: data.sleep)

        let days = try await DailyScorer(database, config: try ScoringConfig.bundled()).scoreHistory(now: Self.now).days
        let scored = days.compactMap(\.recovery)
        #expect(scored.count == days.count - 4)
        #expect(scored.allSatisfy { $0.mode == .lite && $0.confidence != .high })
        #expect(scored.allSatisfy { !$0.contributions.contains { $0.name == "hrv" } })
        #expect(days.allSatisfy { $0.metrics.hrvMs == nil && $0.metrics.sourceProfileID == "whoop_hk" })
        #expect(days.dropFirst(4).allSatisfy { $0.metrics.recoveryMode == .lite })
    }

    @Test func rescoringStoresTheDaysAndIsRepeatable() async throws {
        let (database, scorer) = try await seeded(days: 40)
        let first = try await scorer.rescore(now: Self.now)
        let stored = try await DailyRepository(database).summaries(from: LocalDay(year: 2020, month: 1, day: 1), to: LocalDay(year: 2030, month: 1, day: 1))
        let second = try await scorer.rescore(now: Self.now)
        let again = try await DailyRepository(database).summaries(from: LocalDay(year: 2020, month: 1, day: 1), to: LocalDay(year: 2030, month: 1, day: 1))

        #expect(first.daysScored == 40)
        #expect(second.daysScored == 40)
        #expect(first.lastDay == LocalDay(date: Self.now, timeZone: Self.zone))
        #expect(stored.count == 40)
        #expect(again == stored)
        #expect(try await database.rowCount(in: "cycle") == 40)
        #expect(try await database.rowCount(in: "baseline") > 100)
        let latest = try await DailyRepository(database).latestSummary()
        #expect(latest?.cycle.wakeDay == first.lastDay)
        #expect(latest?.metrics.recovery != nil)
    }

    @Test func theUsersChoiceOfPrimarySourceWins() async throws {
        let (database, scorer) = try await seeded(days: 10)
        let sample = try #require(try await scorer.primarySource())
        #expect(sample.kind == .sample)

        // A second source with one night of sleep and a better priority would win by default.
        let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP")
        let other = try await SourceRepository(database).resolve(origin: band, profileID: "whoop_hk", priority: -1, now: Self.now)
        let night = SleepSession(start: Self.now.addingTimeInterval(-30_000), end: Self.now.addingTimeInterval(-3600), timeZoneID: "UTC", stages: [])
        try await SleepRepository(database).save(night, sourceID: other.id)
        #expect(try await scorer.primarySource()?.id == other.id)

        try await ProfileRepository(database).setSetting(DailyScorer.primarySourceSettingKey, to: sample.id.uuidString)
        #expect(try await scorer.primarySource()?.id == sample.id)
    }

    @Test func anEmptyDatabaseScoresNothing() async throws {
        let database = try AppDatabase.inMemory()
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        #expect(try await scorer.primarySource() == nil)
        #expect(try await scorer.rescore(now: Self.now).daysScored == 0)
        #expect(try await DailyRepository(database).latestSummary() == nil)
    }

    @Test func ninetyDaysRescoreWithinTheBudget() async throws {
        let (_, scorer) = try await seeded(days: 90)
        let summary = try await scorer.rescore(now: Self.now)
        #expect(summary.daysScored == 90)
        // Spec §10: a full rescore of 90 days in under 2 s on the Simulator.
        #expect(summary.seconds < 2, "rescoring 90 days took \(summary.seconds) s")
    }
}

@Suite struct DaysWithoutSleepTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt

    private func strength(at start: Date, load: Double? = 1.0) -> Workout {
        Workout(start: start, end: start.addingTimeInterval(3000), timeZoneID: Self.zone.identifier, type: .strength, muscularLoad: load)
    }

    @Test func someoneWhoOnlyLogsWorkoutsStillGetsDayStrain() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let manual = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: Self.now)
        let workout = strength(at: Self.now.addingTimeInterval(-7200))
        try await WorkoutRepository(database).save(workout, sourceID: manual.id)

        let scorer = DailyScorer(database, config: config)
        #expect(try await scorer.primarySource() == nil)
        let summary = try await scorer.rescore(now: Self.now)

        #expect(summary.daysScored == 1)
        #expect(summary.lastDay == LocalDay(date: Self.now, timeZone: Self.zone))
        let stored = try #require(try await DailyRepository(database).latestSummary())
        // A typical session with no heart rate: muscular load alone, 60 TRIMP-equivalents.
        let expected = Strain.score(load: MuscularLoad.trimpEquivalent(normalisedLoad: 1, config: config.strength), config: config)
        #expect(stored.metrics.dayStrain == expected)
        #expect(stored.metrics.muscularLoad == 60)
        #expect(stored.metrics.cardioLoad == 0)
        #expect(stored.metrics.recovery == nil)
        #expect(stored.metrics.sleepPerformance == nil)
        #expect(stored.cycle.end == nil)
        #expect(try await WorkoutRepository(database).workout(id: workout.id)?.value.strain == expected)
        #expect(try await scorer.scoreHistory(now: Self.now).days.isEmpty)
    }

    @Test func aWorkoutOnADayNothingWasWornAtNightGetsItsOwnDay() async throws {
        let database = try AppDatabase.inMemory()
        let data = SampleDataAdapter(days: 10, endingAt: Self.now, timeZone: Self.zone).dataSet
        try await SampleDataSeeder(database).seed(data, now: Self.now)
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        let before = try await scorer.scoreHistory(now: Self.now)
        #expect(before.daysWithoutSleep.isEmpty)

        // Three days later, with no night recorded since, a workout is logged by hand.
        let later = Self.now.addingTimeInterval(3 * 86_400)
        let manual = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: later)
        let workout = strength(at: later.addingTimeInterval(-3600))
        try await WorkoutRepository(database).save(workout, sourceID: manual.id)
        let after = try await scorer.scoreHistory(now: later)

        #expect(after.days.count == before.days.count)
        #expect(after.daysWithoutSleep.map(\.cycle.wakeDay) == [LocalDay(date: workout.start, timeZone: Self.zone)])
        #expect((after.daysWithoutSleep.first?.metrics.dayStrain ?? 0) > 5)
        #expect(after.workoutScores.contains { $0.id == workout.id && $0.strain > 5 })
        // The days that have a night are scored exactly as before.
        #expect(after.days.dropLast().map(\.metrics.dayStrain) == before.days.dropLast().map(\.metrics.dayStrain))

        let summary = try await scorer.rescore(now: later)
        #expect(summary.daysScored == before.days.count + 1)
        #expect(try await DailyRepository(database).latestSummary()?.cycle.wakeDay == LocalDay(date: workout.start, timeZone: Self.zone))
    }

    @Test func aStrayWorkoutOnADayThatHasANightDoesNotCreateASecondRow() async throws {
        let database = try AppDatabase.inMemory()
        let data = SampleDataAdapter(days: 5, endingAt: Self.now, timeZone: Self.zone).dataSet
        try await SampleDataSeeder(database).seed(data, now: Self.now)
        // Before the first recorded wake-up, on the first wake day: no cycle covers it.
        let firstWake = try #require(data.sleep.filter { !$0.isNap }.map(\.end).min())
        let manual = try await SourceRepository(database).resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: Self.now)
        let workout = strength(at: firstWake.addingTimeInterval(-4000))
        #expect(LocalDay(date: workout.start, timeZone: Self.zone) == LocalDay(date: firstWake, timeZone: Self.zone))
        try await WorkoutRepository(database).save(workout, sourceID: manual.id)

        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        let history = try await scorer.scoreHistory(now: Self.now)
        #expect(history.daysWithoutSleep.isEmpty)
        #expect(history.workoutScores.contains { $0.id == workout.id && $0.strain > 0 })
        #expect(try await scorer.rescore(now: Self.now).daysScored == history.days.count)
    }
}

@Suite struct StrengthWithoutAverageHeartRateTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)

    /// A strength workout as WHOOP writes it to Apple Health: no logged sets, no average heart
    /// rate, but heart-rate samples during the workout.
    @Test func muscularLoadIsEstimatedFromTheSamplesRecordedDuringTheWorkout() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
        let source = try await SourceRepository(database).resolve(origin: band, profileID: "whoop_hk", priority: 0, now: Self.now)
        let start = Self.now.addingTimeInterval(-7200)
        let workout = Workout(start: start, end: start.addingTimeInterval(3600), timeZoneID: "UTC", type: .strength)
        try await WorkoutRepository(database).save(workout, sourceID: source.id, externalID: "hk-1")
        let scorer = DailyScorer(database, config: config)

        // Without any heart rate there is nothing to estimate from.
        let silent = try await scorer.scoreHistory(now: Self.now)
        #expect(silent.daysWithoutSleep.first?.metrics.muscularLoad == 0)

        // One sample a minute at 125 bpm: reserve (125 − 60) ÷ (190 − 60) = 0.5 with the default zones.
        let samples = (0..<60).map { HeartRateSample(timestamp: start.addingTimeInterval(Double($0) * 60), bpm: 125) }
        try await SampleRepository(database).insert(samples, sourceID: source.id)
        let scored = try await scorer.scoreHistory(now: Self.now)
        let expected = MuscularLoad.estimatedTrimpEquivalent(durationMinutes: 60, averageHRReserve: 0.5, config: config.strength)
        let muscular = try #require(scored.daysWithoutSleep.first?.metrics.muscularLoad)
        #expect(abs(muscular - expected) < 1e-9)
        #expect(expected > 10)
    }

    @Test func anAverageTheDeviceReportsStillWins() async throws {
        let database = try AppDatabase.inMemory()
        let config = try ScoringConfig.bundled()
        let watch = RecordOrigin(kind: .healthkit, sourceName: "Watch", productType: "Watch7,5")
        let source = try await SourceRepository(database).resolve(origin: watch, profileID: "apple_watch", priority: 1, now: Self.now)
        let start = Self.now.addingTimeInterval(-7200)
        let workout = Workout(start: start, end: start.addingTimeInterval(3600), timeZoneID: "UTC", type: .strength, averageHeartRate: 151)
        try await WorkoutRepository(database).save(workout, sourceID: source.id, externalID: "hk-2")
        let samples = (0..<60).map { HeartRateSample(timestamp: start.addingTimeInterval(Double($0) * 60), bpm: 125) }
        try await SampleRepository(database).insert(samples, sourceID: source.id)

        let scored = try await DailyScorer(database, config: config).scoreHistory(now: Self.now)
        let expected = MuscularLoad.estimatedTrimpEquivalent(durationMinutes: 60, averageHRReserve: 0.7, config: config.strength)
        let muscular = try #require(scored.daysWithoutSleep.first?.metrics.muscularLoad)
        #expect(abs(muscular - expected) < 1e-9)
    }
}
