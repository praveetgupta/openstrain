import CoreModels
import Foundation
import Scoring
import Testing

// Runs the Swift scoring functions against Tests/Fixtures/core/*.json, whose expected values
// come from the separate reference implementation in Tools/generate_core_fixtures.py.

private struct CoreFixture<Input: Decodable, Expected: Decodable>: Decodable {
    struct Case: Decodable {
        let name: String
        let input: Input
        let expected: Expected
    }

    let algoVersion: String
    let cases: [Case]
}

private struct SleepInput: Decodable {
    struct Stage: Decodable {
        let start: Double
        let end: Double
        let stage: SleepStage
    }

    let start: Double
    let end: Double
    let stages: [Stage]

    var session: SleepSession {
        SleepSession(
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            timeZoneID: "UTC",
            stages: stages.map {
                SleepStageInterval(start: Date(timeIntervalSince1970: $0.start), end: Date(timeIntervalSince1970: $0.end), stage: $0.stage)
            }
        )
    }
}

private func close(_ actual: Double, _ expected: Double, _ tolerance: Double) -> Bool {
    abs(actual - expected) <= max(tolerance, 1e-12)
}

@Suite struct CoreFixtureTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    // MARK: Baselines

    private struct BaselineInput: Decodable {
        struct Night: Decodable {
            let day: LocalDay
            let value: Double
        }

        let metric: BaselineMetric
        let asOf: LocalDay
        let values: [Night]
    }

    private struct BaselineExpected: Decodable {
        struct Value: Decodable {
            let center: Double
            let sd: Double
            let nights: Int
            let isCalibrating: Bool
        }

        let baseline: Value?
        let tolerance: Double
    }

    @Test func baselinesMatchTheReference() throws {
        let fixture = try Fixtures.decode(CoreFixture<BaselineInput, BaselineExpected>.self, from: "core/baselines.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 10)
        for item in fixture.cases {
            let nights = item.input.values.map { NightValue(day: $0.day, value: $0.value) }
            let actual = Baselines.estimate(nights, metric: item.input.metric, asOf: item.input.asOf, config: config)
            guard let expected = item.expected.baseline else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let value = try #require(actual, "\(item.name)")
            #expect(close(value.center, expected.center, item.expected.tolerance), "\(item.name): centre \(value.center)")
            #expect(close(value.sd, expected.sd, item.expected.tolerance), "\(item.name): sd \(value.sd)")
            #expect(value.nights == expected.nights, "\(item.name)")
            #expect(value.isCalibrating == expected.isCalibrating, "\(item.name)")
        }
    }

    // MARK: Nightly HRV

    private struct HRVInput: Decodable {
        struct Pause: Decodable {
            let before: Int
            let seconds: Double
        }

        struct Beats: Decodable {
            let firstBeatAt: Double
            let ms: [Double]
            let pauses: [Pause]?
        }

        struct Sample: Decodable {
            let t: Double
            let valueMs: Double
            let metric: HRVMetric
        }

        let sleep: SleepInput
        let beats: Beats
        let samples: [Sample]

        var intervals: [RRInterval] {
            var pauses: [Int: Double] = [:]
            for pause in beats.pauses ?? [] { pauses[pause.before] = pause.seconds }
            var total = 0.0
            return beats.ms.enumerated().map { index, ms in
                total += ms + (pauses[index] ?? 0) * 1000
                return RRInterval(timestamp: Date(timeIntervalSince1970: beats.firstBeatAt + total / 1000), ms: ms)
            }
        }
    }

    private struct HRVExpected: Decodable {
        struct Value: Decodable {
            let valueMs: Double
            let metric: HRVMetric
            let method: String
            let count: Int
            let isLowConfidence: Bool
        }

        let hrv: Value?
        let tolerance: Double
    }

    @Test func nightlyHRVMatchesTheReference() throws {
        let fixture = try Fixtures.decode(CoreFixture<HRVInput, HRVExpected>.self, from: "core/nightly_hrv.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 9)
        for item in fixture.cases {
            let samples = item.input.samples.map {
                HRVSample(timestamp: Date(timeIntervalSince1970: $0.t), valueMs: $0.valueMs, metric: $0.metric, context: .sleep)
            }
            let actual = NightlyHRV.compute(sleep: item.input.sleep.session, beats: item.input.intervals, samples: samples, config: config)
            guard let expected = item.expected.hrv else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let value = try #require(actual, "\(item.name)")
            #expect(close(value.valueMs, expected.valueMs, item.expected.tolerance), "\(item.name): \(value.valueMs) ms")
            #expect(value.metric == expected.metric, "\(item.name)")
            #expect(value.method.rawValue == expected.method, "\(item.name): \(value.method)")
            #expect(value.count == expected.count, "\(item.name)")
            #expect(value.isLowConfidence == expected.isLowConfidence, "\(item.name)")
        }
    }

    // MARK: Resting heart rate

    private struct RestingInput: Decodable {
        struct Sample: Decodable {
            let t: Double
            let bpm: Double
        }

        let sleep: SleepInput
        let heartRate: [Sample]
        let deviceValue: Double?
    }

    private struct RestingExpected: Decodable {
        struct Value: Decodable {
            let bpm: Double
            let method: RestingHeartRateMethod
            let at: Double?
        }

        let restingHR: Value?
        let tolerance: Double
    }

    @Test func restingHeartRateMatchesTheReference() throws {
        let fixture = try Fixtures.decode(CoreFixture<RestingInput, RestingExpected>.self, from: "core/resting_hr.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 7)
        for item in fixture.cases {
            let samples = item.input.heartRate.map { HeartRateSample(timestamp: Date(timeIntervalSince1970: $0.t), bpm: $0.bpm) }
            let actual = RestingHR.compute(
                sleep: item.input.sleep.session,
                heartRate: samples,
                deviceValue: item.input.deviceValue,
                config: config
            )
            guard let expected = item.expected.restingHR else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let value = try #require(actual, "\(item.name)")
            #expect(close(value.bpm, expected.bpm, item.expected.tolerance), "\(item.name): \(value.bpm) bpm")
            #expect(value.method == expected.method, "\(item.name)")
            #expect(value.at?.timeIntervalSince1970 == expected.at, "\(item.name)")
        }
    }

    // MARK: Strain scale

    private struct StrainInput: Decodable {
        let load: Double
    }

    private struct StrainExpected: Decodable {
        let strain: Double
        let tolerance: Double
    }

    @Test func strainScaleMatchesTheReference() throws {
        let fixture = try Fixtures.decode(CoreFixture<StrainInput, StrainExpected>.self, from: "core/strain_scale.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        for item in fixture.cases {
            let actual = Strain.score(load: item.input.load, config: config)
            #expect(close(actual, item.expected.strain, item.expected.tolerance), "\(item.name): \(actual)")
        }
    }
}

@Suite struct CorePropertyTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    @Test func strainStaysInRangeAndNeverDecreasesWithLoad() {
        var previous = -1.0
        for load in stride(from: 0.0, through: 3000, by: 7) {
            let score = Strain.score(load: load, config: config)
            #expect((0...config.strain.scaleMax).contains(score))
            #expect(score >= previous)
            previous = score
        }
        #expect(Strain.score(load: .nan, config: config) == 0)
        #expect(Strain.score(load: .infinity, config: config) == 0)
    }

    @Test func loadForScoreInvertsTheScale() {
        for score in stride(from: 0.0, through: 21, by: 1.5) {
            let load = Strain.load(forScore: score, config: config)
            #expect(abs(Strain.score(load: load, config: config) - score) < 1e-9)
        }
        #expect(abs(Strain.load(forScore: 21, config: config) - config.strain.maxLoad) < 1e-6)
    }

    @Test func zScoresAreSignedAndClamped() throws {
        let nights = (1...20).map { NightValue(day: LocalDay(year: 2026, month: 11, day: $0), value: 50 + Double($0 % 5)) }
        let december = LocalDay(year: 2026, month: 12, day: 1)
        let baseline = try #require(Baselines.estimate(nights, metric: .restingHeartRate, asOf: december, config: config))
        #expect(Baselines.zScore(of: baseline.center, against: baseline, config: config) == 0)
        #expect(Baselines.zScore(of: baseline.center + baseline.sd, against: baseline, config: config) > 0.99)
        #expect(Baselines.zScore(of: baseline.center - baseline.sd, against: baseline, config: config) < -0.99)
        #expect(Baselines.zScore(of: 500, against: baseline, config: config) == config.baseline.winsorSD)
        #expect(Baselines.zScore(of: -500, against: baseline, config: config) == -config.baseline.winsorSD)
        #expect(Baselines.zScore(of: .nan, against: baseline, config: config) == 0)
    }

    @Test func baselineIgnoresNonFiniteValuesAndNeverHasZeroSpread() throws {
        var nights = (1...10).map { NightValue(day: LocalDay(year: 2026, month: 11, day: $0), value: 14.5) }
        nights.append(NightValue(day: LocalDay(year: 2026, month: 11, day: 11), value: .nan))
        nights.append(NightValue(day: LocalDay(year: 2026, month: 11, day: 12), value: .infinity))
        let asOf = LocalDay(year: 2026, month: 11, day: 20)
        let baseline = try #require(Baselines.estimate(nights, metric: .respiratoryRate, asOf: asOf, config: config))
        #expect(baseline.nights == 10)
        #expect(baseline.sd > 0)
    }

    @Test func lowerOvernightHeartRateNeverRaisesTheRestingValue() throws {
        let start = Date(timeIntervalSince1970: 1_796_601_600)
        let sleep = SleepSession(start: start, end: start.addingTimeInterval(7200), timeZoneID: "UTC", stages: [])
        func night(dip: Double) -> [HeartRateSample] {
            (0..<120).map { minute in
                let bpm = 60 - ((40..<60).contains(minute) ? dip : 0)
                return HeartRateSample(timestamp: start.addingTimeInterval(Double(minute) * 60), bpm: bpm)
            }
        }
        var previous = Double.infinity
        for dip in stride(from: 0.0, through: 12, by: 2) {
            let value = try #require(RestingHR.compute(sleep: sleep, heartRate: night(dip: dip), deviceValue: nil, config: config))
            #expect(value.bpm <= previous)
            previous = value.bpm
        }
        #expect(previous == 48)
    }

    @Test func outOfRangeConfigValuesAreRejectedByName() throws {
        var broken = config
        broken.strain.k = 0
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "strain.k")) { try broken.validate() }
        broken = config
        broken.baseline.minNights = 40
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "baseline.minNights")) { try broken.validate() }
        broken = config
        broken.baseline.sdFloor["rhr"] = nil
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "baseline.sdFloor.rhr")) { try broken.validate() }
        broken = config
        broken.algoVersion = "1.0"
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "algoVersion")) { try broken.validate() }
    }
}
