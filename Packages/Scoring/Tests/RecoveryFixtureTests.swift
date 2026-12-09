import CoreModels
import Foundation
import Scoring
import Testing

// Recovery (spec 7.8, 7.8b) and the strain target (7.8, 7.10) against the Python reference fixtures.

private struct FixtureFile<Input: Decodable, Expected: Decodable>: Decodable {
    struct Case: Decodable {
        let name: String
        let input: Input
        let expected: Expected
    }

    let algoVersion: String
    let cases: [Case]
}

private func close(_ actual: Double, _ expected: Double, _ tolerance: Double) -> Bool {
    abs(actual - expected) <= max(tolerance, 1e-12)
}

private struct ReadingInput: Decodable {
    let value: Double
    let center: Double
    let sd: Double
    let calibrating: Bool

    var reading: MetricReading {
        MetricReading(value: value, baseline: BaselineEstimate(center: center, sd: sd, nights: calibrating ? 5 : 30, isCalibrating: calibrating))
    }
}

private struct RecoveryInput: Decodable {
    struct Values: Decodable {
        let lnHRV: ReadingInput?
        let hrvIsLowConfidence: Bool?
        let restingHR: ReadingInput?
        let sleepPerformance: Double?
        let respiratoryRate: ReadingInput?
        let temperature: ReadingInput?
        let spo2: ReadingInput?
    }

    let mode: RecoveryMode
    let usesSparseHRV: Bool
    let inputs: Values

    var recoveryInputs: RecoveryInputs {
        RecoveryInputs(
            lnHRV: inputs.lnHRV?.reading,
            hrvIsLowConfidence: inputs.hrvIsLowConfidence ?? false,
            restingHR: inputs.restingHR?.reading,
            sleepPerformance: inputs.sleepPerformance,
            respiratoryRate: inputs.respiratoryRate?.reading,
            temperature: inputs.temperature?.reading,
            spo2: inputs.spo2?.reading
        )
    }
}

private struct RecoveryExpected: Decodable {
    struct Part: Decodable {
        let name: String
        let weight: Double
        let zScore: Double
        let pointsDelta: Double
    }

    struct Value: Decodable {
        let score: Int
        let band: RecoveryBand
        let combinedZ: Double
        let confidence: String
        let isCalibrating: Bool
        let contributions: [Part]
    }

    let recovery: Value?
    let tolerance: Double
}

private struct TargetInput: Decodable {
    let band: RecoveryBand
    let dailyStrain: [Double]
}

private struct TargetExpected: Decodable {
    let acwr: Double?
    let range: [Double]
    let tolerance: Double
}

@Suite struct RecoveryFixtureTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    @Test func recoveryMatchesTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<RecoveryInput, RecoveryExpected>.self, from: "core/recovery.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 22)
        for item in fixture.cases {
            let actual = Recovery.score(item.input.recoveryInputs, mode: item.input.mode, usesSparseHRV: item.input.usesSparseHRV, config: config)
            guard let expected = item.expected.recovery else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let value = try #require(actual, "\(item.name)")
            let tolerance = item.expected.tolerance
            #expect(value.score == expected.score, "\(item.name): \(value.score)")
            #expect(value.band == expected.band, "\(item.name)")
            #expect(value.mode == item.input.mode, "\(item.name)")
            #expect(close(value.combinedZ, expected.combinedZ, tolerance), "\(item.name): z \(value.combinedZ)")
            #expect(value.confidence.rawValue == expected.confidence, "\(item.name): \(value.confidence)")
            #expect(value.isCalibrating == expected.isCalibrating, "\(item.name)")
            #expect(value.contributions.map(\.name) == expected.contributions.map(\.name), "\(item.name)")
            for (part, wanted) in zip(value.contributions, expected.contributions) {
                #expect(close(part.weight, wanted.weight, tolerance), "\(item.name): weight of \(part.name)")
                #expect(close(part.zScore, wanted.zScore, tolerance), "\(item.name): z of \(part.name)")
                #expect(close(part.pointsDelta, wanted.pointsDelta, 1e-7), "\(item.name): points of \(part.name)")
            }
        }
    }

    @Test func strainTargetMatchesTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<TargetInput, TargetExpected>.self, from: "core/strain_target.json")
        #expect(fixture.cases.count >= 10)
        for item in fixture.cases {
            let ratio = StrainTarget.acwr(dailyStrain: item.input.dailyStrain, config: config)
            if let expected = item.expected.acwr {
                let value = try #require(ratio, "\(item.name)")
                #expect(close(value, expected, item.expected.tolerance), "\(item.name): ratio \(value)")
            } else {
                #expect(ratio == nil, "\(item.name)")
            }
            let range = StrainTarget.range(for: item.input.band, acwr: ratio, config: config)
            #expect([range.lowerBound, range.upperBound] == item.expected.range, "\(item.name): \(range)")
        }
    }
}

@Suite struct RecoveryPropertyTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    private func reading(_ value: Double, _ center: Double, _ sd: Double) -> MetricReading {
        MetricReading(value: value, baseline: BaselineEstimate(center: center, sd: sd, nights: 30, isCalibrating: false))
    }

    private func inputs(hrv: Double = 4.0, rhr: Double = 54, sleep: Double = 0.85) -> RecoveryInputs {
        RecoveryInputs(
            lnHRV: reading(hrv, 4.0, 0.15),
            restingHR: reading(rhr, 54, 2.5),
            sleepPerformance: sleep,
            respiratoryRate: reading(14.5, 14.5, 0.4),
            temperature: reading(35.8, 35.8, 0.15)
        )
    }

    @Test func higherHRVNeverLowersRecoveryAllElseEqual() throws {
        var previous = -1
        for step in 0...40 {
            let value = try #require(Recovery.score(inputs(hrv: 3.4 + Double(step) * 0.03), mode: .full, usesSparseHRV: false, config: config))
            #expect(value.score >= previous)
            #expect((0...100).contains(value.score))
            previous = value.score
        }
    }

    @Test func higherRestingHeartRateNeverRaisesRecovery() throws {
        for mode in [RecoveryMode.full, .lite] {
            var previous = 101
            for bpm in stride(from: 44.0, through: 66, by: 1) {
                let value = try #require(Recovery.score(inputs(rhr: bpm), mode: mode, usesSparseHRV: false, config: config))
                #expect(value.score <= previous)
                previous = value.score
            }
        }
    }

    @Test func betterSleepNeverLowersRecovery() throws {
        var previous = -1
        for percent in stride(from: 30, through: 100, by: 5) {
            let value = try #require(Recovery.score(inputs(sleep: Double(percent) / 100), mode: .lite, usesSparseHRV: false, config: config))
            #expect(value.score >= previous)
            previous = value.score
        }
    }

    @Test func pointsOfTheContributionsExplainTheDistanceFromATypicalNight() throws {
        // With a single input off baseline, its points equal the whole difference from a typical night.
        let typical = try #require(Recovery.score(inputs(), mode: .full, usesSparseHRV: false, config: config))
        let better = try #require(Recovery.score(inputs(hrv: 4.2), mode: .full, usesSparseHRV: false, config: config))
        let hrv = try #require(better.contributions.first { $0.name == "hrv" })
        #expect(abs(hrv.pointsDelta - Double(better.score - typical.score)) < 1)
        #expect(hrv.rawValue.map { abs($0 - exp(4.2)) < 1e-9 } == true)
    }

    @Test func bandLimitsFollowTheConfig() {
        #expect(Recovery.band(for: 67, config: config) == .green)
        #expect(Recovery.band(for: 66, config: config) == .yellow)
        #expect(Recovery.band(for: 34, config: config) == .yellow)
        #expect(Recovery.band(for: 33, config: config) == .red)
        #expect(Recovery.band(for: 0, config: config) == .red)
    }

    @Test func recoveryConfigRangesAreEnforced() {
        var broken = config
        broken.recovery.fullWeights.hrv = 0.6
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "recovery.fullWeights")) { try broken.validate() }
        broken = config
        broken.recovery.yellowFrom = 70
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "recovery.yellowFrom")) { try broken.validate() }
        broken = config
        broken.strainTarget.green = [18, 14]
        #expect(throws: ScoringConfig.ConfigError.outOfRange(field: "strainTarget.green")) { try broken.validate() }
    }
}
