import CoreModels
import Foundation
import Testing
@testable import Scoring

@Suite struct ScoringReviewTests {
    private let config: ScoringConfig
    private let start = Date(timeIntervalSince1970: 1_796_601_600)

    init() throws {
        config = try ScoringConfig.bundled()
    }

    private var sleep: SleepSession {
        SleepSession(start: start, end: start.addingTimeInterval(600), timeZoneID: "UTC", stages: [])
    }

    @Test func rmssdDoesNotPairBeatsAcrossARecordingGap() throws {
        let beats = [1000.0, 1200.0].enumerated().flatMap { block, midpoint in
            var offset = block == 0 ? 210.0 : 350.0
            return (0..<110).map { index in
                let ms = midpoint + (index.isMultiple(of: 2) ? -10 : 10)
                offset += ms / 1000
                return RRInterval(timestamp: start.addingTimeInterval(offset), ms: ms)
            }
        }
        let result = try #require(NightlyHRV.compute(sleep: sleep, beats: beats, samples: [], config: config))
        // Each contiguous pair differs by 20 ms. The recording gap contributes no pair.
        #expect(abs(result.valueMs - 20) < 1e-9)
    }

    @Test func zeroRMSSDFallsBackToPositiveOvernightSDNN() throws {
        let beats = (211...330).map { RRInterval(timestamp: start.addingTimeInterval(Double($0)), ms: 1000) }
        let samples = [HRVSample(timestamp: start.addingTimeInterval(300), valueMs: 48, metric: .sdnn)]
        let result = try #require(NightlyHRV.compute(sleep: sleep, beats: beats, samples: samples, config: config))
        #expect(result.method == .samplesDuringSleep && result.valueMs == 48 && result.lnValue.isFinite)
    }

    @Test(arguments: [
        ("2026-03-07T23:00:00-05:00", "2026-03-08T07:00:00-04:00"),
        ("2026-10-31T23:00:00-04:00", "2026-11-01T07:00:00-05:00")
    ])
    func identicalLocalSleepAndWakeTimesStayConsistentAcrossDST(startText: String, endText: String) throws {
        let parser = ISO8601DateFormatter()
        let start = try #require(parser.date(from: startText))
        let end = try #require(parser.date(from: endText))
        let night = SleepSession(start: start, end: end, timeZoneID: "America/New_York", stages: [])
        let regularNight = SleepTiming(startMinuteOfDay: 23 * 60, lengthMinutes: 8 * 60)
        #expect(SleepScoring.consistency(tonight: SleepTiming(night), previous: [regularNight], config: config) == 1)
    }

    @Test func rollingRestingHRIncludesTheWindowEndingAtWake() throws {
        let samples = [420.0, 480, 540].map { HeartRateSample(timestamp: start.addingTimeInterval($0), bpm: 50) }
        let result = RestingHR.compute(sleep: sleep, heartRate: samples, deviceValue: 60, config: config)
        // The last five minutes are inside the session and contain all three observations.
        #expect(result?.bpm == 50)
    }

    @Test func oxygenPenaltyUsesItsOwnThresholdWhenZScoresAreClipped() throws {
        var config = config
        config.recovery.spo2PenaltyBelowSD = 4
        try config.validate()
        let rhr = MetricReading(value: 60, baseline: BaselineEstimate(center: 60, sd: 1, nights: 30, isCalibrating: false))
        let oxygen = MetricReading(value: 91, baseline: BaselineEstimate(center: 96, sd: 1, nights: 30, isCalibrating: false))
        let inputs = RecoveryInputs(restingHR: rhr, spo2: oxygen)
        let result = try #require(Recovery.score(inputs, mode: .lite, usesSparseHRV: false, config: config))
        #expect(result.combinedZ == -config.recovery.spo2Penalty)
    }

    @Test func workloadRatioReadsDatedDaysAndCountsMissingDatesAsZero() {
        let today = LocalDay(year: 2026, month: 12, day: 7)
        let contiguous = (1...28).map { 8.0 + Double($0 % 5) }
        var byDay: [LocalDay: Double] = [:]
        for (offset, strain) in zip((1...28).reversed(), contiguous) { byDay[today.adding(days: -offset)] = strain }
        #expect(StrainTarget.acwr(strainByDay: byDay, before: today, config: config) == StrainTarget.acwr(dailyStrain: contiguous, config: config))

        // Older rows only: the last week is empty however few rows are left.
        let old = byDay.filter { $0.key < today.adding(days: -7) }
        #expect(StrainTarget.acwr(strainByDay: old, before: today, config: config) == 0)
        // The scored day and later days are not part of the ratio.
        var withToday = byDay
        withToday[today] = 21
        withToday[today.adding(days: 1)] = 21
        #expect(StrainTarget.acwr(strainByDay: withToday, before: today, config: config) == StrainTarget.acwr(dailyStrain: contiguous, config: config))
        // Fewer than `acwrMinDays` dates since the first row: no ratio.
        let recent = byDay.filter { $0.key >= today.adding(days: -(config.strainTarget.acwrMinDays - 1)) }
        #expect(StrainTarget.acwr(strainByDay: recent, before: today, config: config) == nil)
        #expect(StrainTarget.acwr(strainByDay: [:], before: today, config: config) == nil)
    }

    @Test func versionRequiresNonnegativeComponents() {
        var config = config
        config.algoVersion = "-1.0.0"
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "algoVersion")) { try config.validate() }
    }
}
