import CoreModels
import Foundation
import Scoring
import Storage
import Testing
@testable import OpenStrain

@Suite struct HealthMonitorTests {
    private let day = LocalDay(year: 2026, month: 12, day: 7)
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    private func summary(_ offset: Int, hrv: Double?, rhr: Double?, temperature: Double? = nil, metric: HRVMetric = .sdnn) -> DailySummary {
        let cycle = Cycle(start: Date(timeIntervalSince1970: 0), wakeDay: day.adding(days: offset), timeZoneID: "UTC")
        var metrics = DailyMetrics(cycleID: cycle.id, computedAt: Date(timeIntervalSince1970: 0), algoVersion: "1.0.0")
        metrics.hrvMs = hrv
        metrics.hrvMetric = hrv == nil ? nil : metric
        metrics.restingHeartRate = rhr
        metrics.temperatureDeltaCelsius = temperature
        return DailySummary(cycle: cycle, metrics: metrics)
    }

    private func baseline(_ metric: BaselineMetric, _ offset: Int, mean: Double, sd: Double, hrv: HRVMetric? = nil) -> Baseline {
        Baseline(metric: metric, sourceID: nil, hrvMetric: hrv, windowDays: 30, mean: mean, sd: sd, sampleCount: 20, asOf: day.adding(days: offset))
    }

    @Test func eachPointCarriesTheUsualRangeOfItsOwnMorning() throws {
        let series = HealthMonitor.series(
            summaries: [summary(-1, hrv: 50, rhr: 54), summary(0, hrv: 70, rhr: 50)],
            baselines: [
                .lnHRV: [baseline(.lnHRV, -1, mean: log(50), sd: 0.1, hrv: .sdnn), baseline(.lnHRV, 0, mean: log(52), sd: 0.1, hrv: .sdnn)],
                .restingHeartRate: [baseline(.restingHeartRate, 0, mean: 54, sd: 2)]
            ]
        )
        #expect(series.map(\.vital) == [.hrv, .restingHR])
        let hrv = try #require(series.first)
        #expect(hrv.points.map(\.value) == [50, 70])
        #expect(abs((hrv.points.first?.usualLow ?? 0) - 50 * exp(-0.1)) < 1e-9)
        #expect(abs((hrv.points.last?.usualHigh ?? 0) - 52 * exp(0.1)) < 1e-9)
        #expect(hrv.status == .above)

        let resting = try #require(series.last)
        #expect(resting.points.first?.usualLow == nil)
        #expect(resting.points.last?.usualLow == 52)
        #expect(resting.points.last?.usualHigh == 56)
        #expect(resting.status == .below)
    }

    @Test func hrvIsOnlyComparedWithABaselineOfTheSameMetric() {
        let series = HealthMonitor.series(
            summaries: [summary(0, hrv: 40, rhr: nil, metric: .rmssd)],
            baselines: [.lnHRV: [baseline(.lnHRV, 0, mean: log(50), sd: 0.1, hrv: .sdnn)]]
        )
        #expect(series.first?.points.first?.usualLow == nil)
        #expect(series.first?.status == .noBaseline)
    }

    @Test func temperatureRangeIsAroundZeroAndVitalsWithoutValuesAreLeftOut() {
        let series = HealthMonitor.series(
            summaries: [summary(0, hrv: nil, rhr: nil, temperature: 0.1)],
            baselines: [.wristTemperature: [baseline(.wristTemperature, 0, mean: 35.8, sd: 0.15)]]
        )
        #expect(series.map(\.vital) == [.temperature])
        #expect(series.first?.points.first?.usualLow == -0.15)
        #expect(series.first?.points.first?.usualHigh == 0.15)
        #expect(series.first?.status == .withinUsual)
        #expect(HealthMonitor.series(summaries: [], baselines: [:]).isEmpty)
    }

    @Test func wordingStaysWithinWellnessLanguage() {
        let banned = ["diagnos", "disease", "illness", "sick", "abnormal", "normal", "afib", "infection", "medical", "risk"]
        let texts = [VitalStatus.withinUsual, .above, .below, .noBaseline].map(\.text) + Vital.allCases.map(\.title)
        for text in texts {
            #expect(banned.allSatisfy { !text.lowercased().contains($0) }, "\(text)")
        }
        #expect(Vital.temperature.text(0.34) == "+0.3 °C")
        #expect(Vital.spo2.text(96.6) == "97%")
    }

    @Test func sampleDataGivesFiveVitalsWithRangesForEveryRange() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 100, now: now, timeZone: TimeZone(identifier: "Asia/Kolkata") ?? .gmt)
        try await services.rescore(now: now)
        for days in HealthMonitor.ranges {
            let series = try await HealthMonitor.load(days: days, from: services)
            #expect(series.map(\.vital) == Vital.allCases)
            #expect(series.allSatisfy { $0.points.count == days }, "\(days) days: \(series.map(\.points.count))")
            #expect(series.allSatisfy { $0.latest?.usualLow != nil && $0.status != .noBaseline })
            #expect(series.allSatisfy { item in item.points.allSatisfy { ($0.usualLow ?? 0) <= ($0.usualHigh ?? 0) } })
        }
        #expect(try await HealthMonitor.load(days: 30, from: AppServices.inMemory()).isEmpty)
    }
}

@Suite struct ScoreTrendTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func importedScoresAreASeparateSeriesOnTheSameScale() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 40, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        let end = try #require(try await services.daily.latestSummary()?.cycle.wakeDay)
        try await services.daily.save([
            ImportedDayScore(day: end.adding(days: -1), source: .whoopExport, recovery: 64, dayStrain: 11.2, sleepPerformance: 0.88),
            ImportedDayScore(day: end.adding(days: -40), source: .whoopExport, recovery: 20)
        ])

        let trends = try await ScoreTrend.load(days: 30, from: services)
        #expect(trends.map(\.kind) == [.recovery, .strain, .sleep])
        let recovery = try #require(trends.first)
        #expect(recovery.ours.count == 30)
        #expect(recovery.ours.allSatisfy { (0...100).contains($0.value) })
        #expect(recovery.imported.map(\.value) == [64])
        #expect(trends[1].imported.map(\.value) == [11.2])
        #expect(trends[2].imported.map(\.value) == [88])
        #expect(trends[2].ours.allSatisfy { (0...100).contains($0.value) })
        #expect(trends[1].ours.allSatisfy { (0...21).contains($0.value) })
    }

    @Test func importedHistoryAloneStillShowsATrend() async throws {
        let services = AppServices.inMemory()
        #expect(try await ScoreTrend.load(days: 30, from: services).isEmpty)
        try await services.daily.save([ImportedDayScore(day: LocalDay(year: 2026, month: 11, day: 3), source: .whoopExport, recovery: 55)])
        let trends = try await ScoreTrend.load(days: 7, from: services)
        #expect(trends.first?.imported.map(\.value) == [55])
        #expect(trends.first?.ours.isEmpty == true)
    }
}

@Suite struct TodayPerformanceTests {
    /// Spec §10: Today under 300 ms from the cache with two years of data. This measures reading
    /// and assembling what Today shows, not SwiftUI drawing it.
    @Test func todayLoadsFromTheCacheWithinTheBudgetWithTwoYearsOfData() async throws {
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 730, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        let config = try ScoringConfig.bundled()
        let clock = ContinuousClock()

        _ = try await TodaySnapshot.load(from: services, config: config)
        var snapshot: TodaySnapshot?
        let today = try await clock.measure { snapshot = try await TodaySnapshot.load(from: services, config: config) }
        #expect(snapshot?.recovery != nil)
        #expect(today < .milliseconds(300), "Today snapshot took \(today)")

        // The detail screens reuse the days kept from the last rescore instead of scoring again.
        let day = try #require(snapshot?.day)
        let detail = try await clock.measure { _ = try await DayDetail.load(day: day, services: services) }
        #expect(detail < .milliseconds(300), "day detail took \(detail)")
        let monitor = try await clock.measure { _ = try await HealthMonitor.load(days: 90, from: services) }
        #expect(monitor < .milliseconds(300), "Health Monitor took \(monitor)")
    }
}

@Suite struct ChartSummaryTests {
    private let day = LocalDay(year: 2026, month: 12, day: 7)

    @Test func aVitalChartIsReadAsLowestHighestAndLatest() {
        let points = [52.0, 44.0, 61.0, 48.0].enumerated().map {
            VitalPoint(day: day.adding(days: $0.offset - 3), value: $0.element, usualLow: nil, usualHigh: nil)
        }
        #expect(VitalSeries(vital: .hrv, points: points).spokenSummary == "Lowest 44 ms, highest 61 ms, latest 48 ms.")
        #expect(VitalSeries(vital: .restingHR, points: []).spokenSummary == "No values")
    }

    @Test func aScoreChartSaysWhenImportedScoresAreShownToo() {
        let ours = [10.26, 14.0].enumerated().map { ScoreTrend.Point(day: day.adding(days: $0.offset), value: $0.element) }
        let imported = [ScoreTrend.Point(day: day, value: 11.2)]
        #expect(ScoreTrend(kind: .strain, ours: ours, imported: []).spokenSummary == "Lowest 10.3, highest 14.0, latest 14.0.")
        #expect(ScoreTrend(kind: .strain, ours: ours, imported: imported).spokenSummary.hasSuffix("1 days of imported scores are also shown."))
        #expect(ScoreTrend(kind: .recovery, ours: [], imported: imported).spokenSummary == "1 days of imported scores.")
        #expect(ScoreTrend(kind: .recovery, ours: [], imported: []).spokenSummary == "No values")
    }
}
