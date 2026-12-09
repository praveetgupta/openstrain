import CoreModels
import Foundation
import Testing
@testable import Storage

@Suite struct DailyRepositoryTests {
    private func cycle(_ day: LocalDay, wakeMinute: Double) -> Cycle {
        Cycle(start: Fixture.at(wakeMinute), wakeDay: day, timeZoneID: "Asia/Kolkata")
    }

    private func fullMetrics(for cycle: Cycle) -> DailyMetrics {
        var metrics = DailyMetrics(cycleID: cycle.id, computedAt: Fixture.at(500), algoVersion: "1.0.0")
        metrics.hrvMs = 47.5
        metrics.hrvMetric = .sdnn
        metrics.restingHeartRate = 52
        metrics.respiratoryRate = 14.6
        metrics.spo2Percent = 97
        metrics.temperatureDeltaCelsius = -0.2
        metrics.sleepNeedSeconds = 28_800
        metrics.sleepActualSeconds = 26_100
        metrics.sleepPerformance = 0.91
        metrics.sleepConsistency = 0.74
        metrics.sleepDebtSeconds = 1800
        metrics.recovery = 64
        metrics.recoveryMode = .full
        metrics.dayStrain = 11.3
        metrics.cardioLoad = 88
        metrics.muscularLoad = 1.2
        metrics.stressAverage = 1.1
        metrics.kilocalories = 2450
        metrics.steps = 9120
        metrics.sourceProfileID = "apple_watch"
        return metrics
    }

    @Test func thereIsOneCyclePerWakeDay() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        let first = try await repository.save(cycle(Fixture.day, wakeMinute: 390))
        var later = cycle(Fixture.day, wakeMinute: 400)
        later.end = Fixture.at(1830)
        let updated = try await repository.save(later)

        #expect(updated.id == first.id)
        #expect(try await database.rowCount(in: "cycle") == 1)
        let stored = try await repository.cycle(wakeDay: Fixture.day)
        #expect(stored?.start == Fixture.at(400))
        #expect(stored?.end == Fixture.at(1830))
        #expect(try await repository.cycle(wakeDay: Fixture.day.adding(days: 1)) == nil)
    }

    @Test func metricsRoundTripWithEveryField() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        let stored = try await repository.save(cycle(Fixture.day, wakeMinute: 390))
        let metrics = fullMetrics(for: stored)
        try await repository.save(metrics)
        #expect(try await repository.latestSummary() == DailySummary(cycle: stored, metrics: metrics))
    }

    @Test func emptyMetricsStayEmptyAndSavingAgainReplaces() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        let stored = try await repository.save(cycle(Fixture.day, wakeMinute: 390))
        let empty = DailyMetrics(cycleID: stored.id, computedAt: Fixture.at(400), algoVersion: "1.0.0")
        try await repository.save(empty)
        #expect(try await repository.latestSummary()?.metrics == empty)

        var lite = empty
        lite.recovery = 58
        lite.recoveryMode = .lite
        try await repository.save(lite)
        #expect(try await repository.latestSummary()?.metrics == lite)
        #expect(try await database.rowCount(in: "daily_metrics") == 1)
    }

    @Test func summariesCoverAnInclusiveDayRangeAndSkipCyclesWithoutMetrics() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        var saved: [Cycle] = []
        for offset in 0..<4 {
            saved.append(try await repository.save(cycle(Fixture.day.adding(days: offset), wakeMinute: 390 + Double(offset) * 1440)))
        }
        for stored in saved.dropLast() {
            try await repository.save(fullMetrics(for: stored))
        }

        let range = try await repository.summaries(from: Fixture.day.adding(days: 1), to: Fixture.day.adding(days: 3))
        #expect(range.map(\.cycle.wakeDay) == [Fixture.day.adding(days: 1), Fixture.day.adding(days: 2)])
        #expect(try await repository.latestSummary()?.cycle.wakeDay == Fixture.day.adding(days: 2))
        #expect(try await repository.cycles(from: Fixture.day, to: Fixture.day.adding(days: 3)).count == 4)
    }

    @Test func baselinesAreSeparatePerSourceAndHRVMetric() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        let watch = UUID()
        let yesterday = Fixture.day.adding(days: -1)
        func hrv(_ metric: HRVMetric, mean: Double, nights: Int, asOf: LocalDay) -> Baseline {
            Baseline(
                metric: .lnHRV,
                sourceID: watch,
                hrvMetric: metric,
                windowDays: 30,
                mean: mean,
                sd: 0.2,
                sampleCount: nights,
                asOf: asOf
            )
        }
        let sdnnOld = hrv(.sdnn, mean: 3.8, nights: 12, asOf: yesterday)
        let sdnnNew = hrv(.sdnn, mean: 3.9, nights: 13, asOf: Fixture.day)
        let rmssd = hrv(.rmssd, mean: 4.4, nights: 5, asOf: Fixture.day)
        let unsourced = Baseline(metric: .restingHeartRate, windowDays: 30, mean: 52, sd: 2, sampleCount: 20, asOf: Fixture.day)
        for baseline in [sdnnOld, sdnnNew, rmssd, unsourced] {
            try await repository.save(baseline)
        }

        #expect(try await repository.baseline(.lnHRV, sourceID: watch, hrvMetric: .sdnn, onOrBefore: Fixture.day) == sdnnNew)
        #expect(try await repository.baseline(.lnHRV, sourceID: watch, hrvMetric: .sdnn, onOrBefore: yesterday) == sdnnOld)
        #expect(try await repository.baseline(.lnHRV, sourceID: watch, hrvMetric: .rmssd, onOrBefore: Fixture.day) == rmssd)
        #expect(try await repository.baseline(.lnHRV, sourceID: UUID(), hrvMetric: .sdnn, onOrBefore: Fixture.day) == nil)
        #expect(try await repository.baseline(.restingHeartRate, sourceID: nil, onOrBefore: Fixture.day) == unsourced)
        #expect(try await repository.baseline(.restingHeartRate, sourceID: nil, onOrBefore: yesterday) == nil)
    }
}

@Suite struct ProfileRepositoryTests {
    @Test func profileIsNilUntilSavedThenRoundTripsAndUpdates() async throws {
        let database = try AppDatabase.inMemory()
        let repository = ProfileRepository(database)
        #expect(try await repository.profile() == nil)

        var profile = UserProfile(
            sexForFormulas: .female,
            birthYear: 1998,
            heightCm: 168,
            weightKg: 61.5,
            maxHeartRateOverride: 192,
            units: .imperial
        )
        try await repository.save(profile)
        #expect(try await repository.profile() == profile)

        profile.weightKg = 60
        profile.sleepBaselineOverrideSeconds = 27_000
        try await repository.save(profile)
        #expect(try await repository.profile() == profile)
        #expect(try await database.rowCount(in: "user_profile") == 1)
    }

    @Test func settingsCanBeSetChangedAndRemoved() async throws {
        let repository = ProfileRepository(try AppDatabase.inMemory())
        #expect(try await repository.setting("primary_source") == nil)
        try await repository.setSetting("primary_source", to: "a")
        try await repository.setSetting("primary_source", to: "b")
        #expect(try await repository.setting("primary_source") == "b")
        try await repository.setSetting("primary_source", to: nil)
        #expect(try await repository.setting("primary_source") == nil)
    }

    @Test func syncCursorsAreKeptPerAdapterAndDataType() async throws {
        let repository = ProfileRepository(try AppDatabase.inMemory())
        try await repository.setSyncCursor(Data([1, 2]), adapter: .healthkit, dataType: .heartRate)
        try await repository.setSyncCursor(Data([3]), adapter: .healthkit, dataType: .sleep)
        try await repository.setSyncCursor(Data([4, 5]), adapter: .healthkit, dataType: .heartRate)

        #expect(try await repository.syncCursor(adapter: .healthkit, dataType: .heartRate) == Data([4, 5]))
        #expect(try await repository.syncCursor(adapter: .healthkit, dataType: .sleep) == Data([3]))
        #expect(try await repository.syncCursor(adapter: .sample, dataType: .heartRate) == nil)

        try await repository.setSyncCursor(nil, adapter: .healthkit, dataType: .heartRate)
        #expect(try await repository.syncCursor(adapter: .healthkit, dataType: .heartRate) == nil)
    }
}

@Suite struct JournalRepositoryTests {
    @Test func questionsKeepCreationOrderAndAnswersAreReplaced() async throws {
        let database = try AppDatabase.inMemory()
        let journal = JournalRepository(database)
        let cycle = try await DailyRepository(database).save(Cycle(start: Fixture.at(390), wakeDay: Fixture.day, timeZoneID: "UTC"))
        var alcohol = JournalQuestion(text: "Alcohol?", kind: .bool)
        let soreness = JournalQuestion(text: "Soreness", kind: .scale)
        try await journal.save(alcohol)
        try await journal.save(soreness)
        alcohol.text = "Any alcohol?"
        try await journal.save(alcohol)
        #expect(try await journal.questions() == [alcohol, soreness])

        try await journal.save([
            JournalEntry(cycleID: cycle.id, questionID: alcohol.id, value: 0),
            JournalEntry(cycleID: cycle.id, questionID: soreness.id, value: 2)
        ])
        try await journal.save([JournalEntry(cycleID: cycle.id, questionID: alcohol.id, value: 1)])

        let answers = try await journal.entries(cycleID: cycle.id)
        #expect(answers.count == 2)
        #expect(try await journal.entries(questionID: alcohol.id).map(\.value) == [1])
    }

    @Test func deletingAQuestionDeletesItsAnswers() async throws {
        let database = try AppDatabase.inMemory()
        let journal = JournalRepository(database)
        let cycle = try await DailyRepository(database).save(Cycle(start: Fixture.at(390), wakeDay: Fixture.day, timeZoneID: "UTC"))
        let question = JournalQuestion(text: "Caffeine after 2 pm?", kind: .bool)
        try await journal.save(question)
        try await journal.save([JournalEntry(cycleID: cycle.id, questionID: question.id, value: 1)])

        try await journal.deleteQuestion(id: question.id)

        #expect(try await journal.questions().isEmpty)
        #expect(try await database.rowCount(in: "journal_entry") == 0)
    }
}

@Suite struct ScoredDaysTests {
    @Test func scoredDaysAndBaselinesAreStoredTogetherAndRescoringKeepsCycleIDs() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        func day(_ offset: Int, recovery: Int) -> DailySummary {
            let cycle = Cycle(start: Fixture.at(390 + Double(offset) * 1440), wakeDay: Fixture.day.adding(days: offset), timeZoneID: "UTC")
            var metrics = DailyMetrics(cycleID: cycle.id, computedAt: Fixture.at(0), algoVersion: "1.0.0")
            metrics.recovery = recovery
            return DailySummary(cycle: cycle, metrics: metrics)
        }
        let baseline = Baseline(metric: .restingHeartRate, windowDays: 30, mean: 52, sd: 2, sampleCount: 9, asOf: Fixture.day)

        let first = try await repository.saveScored([day(0, recovery: 50), day(1, recovery: 60)], baselines: [baseline])
        let second = try await repository.saveScored([day(0, recovery: 55), day(1, recovery: 65)], baselines: [baseline])

        #expect(second.map(\.cycle.id) == first.map(\.cycle.id))
        #expect(try await database.rowCount(in: "cycle") == 2)
        #expect(try await database.rowCount(in: "daily_metrics") == 2)
        #expect(try await database.rowCount(in: "baseline") == 1)
        #expect(try await repository.summaries(from: Fixture.day, to: Fixture.day.adding(days: 1)).map(\.metrics.recovery) == [55, 65])
    }

    @Test func updatingWorkoutScoresLeavesEverythingElseAlone() async throws {
        let database = try AppDatabase.inMemory()
        let source = try await Fixture.source(Fixture.watch, in: database)
        let repository = WorkoutRepository(database)
        let run = Workout(start: Fixture.at(400), end: Fixture.at(440), timeZoneID: "UTC", type: .running, kilocalories: 420, notes: "Easy")
        try await repository.save(run, sourceID: source.id, externalID: "hk-9")

        try await repository.updateScores([(id: run.id, trimp: 70.5, strain: 10.3)])

        var expected = run
        expected.trimp = 70.5
        expected.strain = 10.3
        #expect(try await repository.workout(id: run.id)?.value == expected)
        #expect(try await repository.deleteWorkouts(externalIDs: ["hk-9"], sourceID: source.id) == 1)
    }
}

@Suite struct ImportedScoreTests {
    @Test func importedScoresAreKeptPerDayAndSourceAndReplaced() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        let first = ImportedDayScore(day: Fixture.day, source: .whoopExport, recovery: 64, dayStrain: 11.2, sleepPerformance: 0.88)
        let next = ImportedDayScore(day: Fixture.day.adding(days: 1), source: .whoopExport, recovery: 41)
        try await repository.save([first, next])
        try await repository.save([ImportedDayScore(day: Fixture.day, source: .whoopExport, recovery: 66, dayStrain: 11.2, sleepPerformance: 0.88)])

        let stored = try await repository.importedScores(from: Fixture.day, to: Fixture.day.adding(days: 5), source: .whoopExport)
        #expect(stored.map(\.recovery) == [66, 41])
        #expect(stored.last?.dayStrain == nil)
        #expect(try await repository.importedScores(from: Fixture.day, to: Fixture.day, source: .oura).isEmpty)
        #expect(try await database.rowCount(in: "daily_metrics") == 0)
    }
}

@Suite struct FullRescoreStorageTests {
    @Test func aFullRescoreRemovesWhatIsNoLongerScoredButKeepsCycles() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DailyRepository(database)
        func day(_ offset: Int) -> DailySummary {
            let cycle = Cycle(start: Fixture.at(390 + Double(offset) * 1440), wakeDay: Fixture.day.adding(days: offset), timeZoneID: "UTC")
            var metrics = DailyMetrics(cycleID: cycle.id, computedAt: Fixture.at(0), algoVersion: "1.0.0")
            metrics.recovery = 50 + offset
            return DailySummary(cycle: cycle, metrics: metrics)
        }
        func baseline(_ offset: Int, source: UUID) -> Baseline {
            Baseline(metric: .restingHeartRate, sourceID: source, windowDays: 30, mean: 52, sd: 2, sampleCount: 9, asOf: Fixture.day.adding(days: offset))
        }
        let oldSource = UUID()
        let newSource = UUID()
        try await repository.saveScored([day(0), day(1), day(2)], baselines: [baseline(0, source: oldSource), baseline(1, source: oldSource)])
        try await repository.saveScored([day(1), day(2)], baselines: [baseline(1, source: newSource)], replacingAll: true)

        #expect(try await database.rowCount(in: "cycle") == 3)
        #expect(try await database.rowCount(in: "daily_metrics") == 2)
        let stored = try await repository.baselines(.restingHeartRate, from: Fixture.day, to: Fixture.day.adding(days: 9))
        #expect(stored.map(\.sourceID) == [newSource])
        #expect(stored.map(\.asOf) == [Fixture.day.adding(days: 1)])
        #expect(try await repository.baselines(.spo2, from: Fixture.day, to: Fixture.day.adding(days: 9)).isEmpty)
        #expect(try await repository.summaries(from: Fixture.day, to: Fixture.day.adding(days: 9)).map(\.metrics.recovery) == [51, 52])
    }
}
