import CoreModels
import Foundation
import Storage
import Testing
@testable import OpenStrain

@MainActor
@Suite struct WeeklyReportTests {
    let services = AppServices.inMemory()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let utc = TimeZone(secondsFromGMT: 0) ?? .current

    private func report() -> WeeklyReportModel {
        let now = now
        return WeeklyReportModel(database: services.database, now: { now }, timeZone: utc)
    }

    private func saveDay(daysAgo: Int, recovery: Int, strain: Double, sleepHours: Double) async throws {
        let day = LocalDay(date: now, timeZone: utc).adding(days: -daysAgo)
        let start = try #require(day.start(in: utc))
        let cycle = try await services.daily.save(Cycle(start: start, wakeDay: day, timeZoneID: "UTC"))
        var metrics = DailyMetrics(cycleID: cycle.id, computedAt: now, algoVersion: "test")
        metrics.recovery = recovery
        metrics.dayStrain = strain
        metrics.sleepActualSeconds = sleepHours * 3600
        metrics.sleepPerformance = sleepHours / 8
        try await services.daily.save(metrics)
    }

    @Test func anEmptyDatabaseGivesAnEmptyReport() async {
        let model = report()
        await model.reload()
        #expect(model.thisWeek.daysWithScores == 0 && model.thisWeek.recovery == nil)
        #expect(model.workoutCount == 0 && model.muscles.isEmpty && model.records.isEmpty)
        #expect(model.weekEnd == LocalDay(date: now, timeZone: utc))
        #expect(model.weekStart == model.weekEnd?.adding(days: -6))
        #expect(model.errorMessage == nil)
    }

    @Test func averagesCoverSevenDaysAndCompareWithTheSevenBefore() async throws {
        for daysAgo in 0...6 { try await saveDay(daysAgo: daysAgo, recovery: 60 + daysAgo, strain: 10, sleepHours: 7) }
        for daysAgo in 7...13 { try await saveDay(daysAgo: daysAgo, recovery: 50, strain: 12, sleepHours: 6) }
        try await saveDay(daysAgo: 14, recovery: 5, strain: 1, sleepHours: 1)
        let model = report()
        await model.reload()
        #expect(model.thisWeek.daysWithScores == 7 && model.lastWeek.daysWithScores == 7)
        #expect(model.thisWeek.recovery == 63)
        #expect(model.lastWeek.recovery == 50)
        #expect(model.thisWeek.dayStrain == 10 && model.thisWeek.sleepHours == 7)
        #expect(abs((model.thisWeek.sleepPerformance ?? 0) - 0.875) < 1e-9)
    }

    @Test func strengthTrainingIsSummedPerMuscleForTheWeek() async throws {
        let source = try await services.manualSourceID(now: now)
        func workout(daysAgo: Double, minutes: Double, chest: Double) async throws {
            let start = now.addingTimeInterval(-daysAgo * 86_400)
            let item = Workout(start: start, end: start.addingTimeInterval(minutes * 60), timeZoneID: "UTC", type: .strength)
            try await services.workouts.save(item, sourceID: source)
            try await services.workouts.replaceStimulus(workoutID: item.id, with: [
                MuscleStimulus(workoutID: item.id, muscle: .chest, stimulus: chest),
                MuscleStimulus(workoutID: item.id, muscle: .triceps, stimulus: chest / 2)
            ])
            try await services.workouts.add([
                PersonalRecord(exerciseID: "Barbell_Squat", kind: .weight, value: 100, achievedAt: start)
            ])
        }
        try await workout(daysAgo: 1, minutes: 60, chest: 6)
        try await workout(daysAgo: 3, minutes: 45, chest: 4)
        try await workout(daysAgo: 20, minutes: 90, chest: 50)
        let run = Workout(start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600), timeZoneID: "UTC", type: .running)
        try await services.workouts.save(run, sourceID: source)

        let model = report()
        await model.reload()
        #expect(model.workoutCount == 2)
        #expect(model.trainingSeconds == 105 * 60)
        #expect(model.muscles == [
            WeeklyReportModel.MuscleVolume(muscle: .chest, effectiveSets: 10),
            WeeklyReportModel.MuscleVolume(muscle: .triceps, effectiveSets: 5)
        ])
        #expect(model.records.count == 2)
    }

    @Test func changesAndDurationsReadNaturally() {
        #expect(WeeklyReportModel.change(63, 50) == "+13")
        #expect(WeeklyReportModel.change(50, 63) == "−13")
        #expect(WeeklyReportModel.change(50.2, 50) == "no change")
        #expect(WeeklyReportModel.change(10.5, 12, digits: 1) == "−1.5")
        #expect(WeeklyReportModel.change(nil, 12) == nil && WeeklyReportModel.change(12, nil) == nil)
        #expect(WeeklyReportView.duration(105 * 60) == "1 h 45 min")
        #expect(WeeklyReportView.duration(45 * 60) == "45 min")
        #expect(WeekAverages([]).recovery == nil)
    }
}
