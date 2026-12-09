import CoreModels
import Foundation
import Scoring
import Testing

// Sleep (spec 7.4), zones (7.5) and cardio load (7.6) against the Python reference fixtures.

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

private struct ProfileInput: Decodable {
    let age: Int?
    let maxOverride: Double?
    let restOverride: Double?
    let observedMax: Double?
    let baselineRest: Double?

    func zones(config: ScoringConfig) -> HeartRateZones {
        let profile = UserProfile(maxHeartRateOverride: maxOverride, restingHeartRateOverride: restOverride)
        return HeartRateZones(profile: profile, age: age, observedMax: observedMax, baselineRestHR: baselineRest, config: config)
    }
}

@Suite struct SleepAndCardioFixtureTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    // MARK: Sleep need

    private struct NeedInput: Decodable {
        struct Night: Decodable {
            let asleepSeconds: Double
            let needSeconds: Double
            let precedingDayStrain: Double?
        }

        let history: [Night]
        let dayStrain: Double?
        let napSeconds: Double
        let overrideSeconds: Double?
    }

    private struct NeedExpected: Decodable {
        let baseline: Double
        let strainAdjustment: Double
        let debtAdjustment: Double
        let napCredit: Double
        let total: Double
        let debt: Double
        let tolerance: Double
    }

    @Test func sleepNeedMatchesTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<NeedInput, NeedExpected>.self, from: "core/sleep_need.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 15)
        for item in fixture.cases {
            let history = item.input.history.map {
                SleepHistoryNight(asleepSeconds: $0.asleepSeconds, needSeconds: $0.needSeconds, precedingDayStrain: $0.precedingDayStrain)
            }
            let need = SleepScoring.need(
                history: history,
                dayStrain: item.input.dayStrain,
                napSeconds: item.input.napSeconds,
                overrideSeconds: item.input.overrideSeconds,
                config: config
            )
            let expected = item.expected
            let tolerance = expected.tolerance
            #expect(close(need.baseline, expected.baseline, tolerance), "\(item.name): baseline \(need.baseline)")
            #expect(close(need.strainAdjustment, expected.strainAdjustment, tolerance), "\(item.name): strain \(need.strainAdjustment)")
            #expect(close(need.debtAdjustment, expected.debtAdjustment, tolerance), "\(item.name): debt adj \(need.debtAdjustment)")
            #expect(close(need.napCredit, expected.napCredit, tolerance), "\(item.name): nap \(need.napCredit)")
            #expect(close(need.total, expected.total, tolerance), "\(item.name): total \(need.total)")
            #expect(close(SleepScoring.debt(history: history, config: config), expected.debt, tolerance), "\(item.name): debt")
        }
    }

    // MARK: Consistency

    private struct TimingInput: Decodable {
        let startMinuteOfDay: Int
        let lengthMinutes: Int

        var timing: SleepTiming { SleepTiming(startMinuteOfDay: startMinuteOfDay, lengthMinutes: lengthMinutes) }
    }

    private struct ConsistencyInput: Decodable {
        let tonight: TimingInput
        let previous: [TimingInput]
    }

    private struct ConsistencyExpected: Decodable {
        let consistency: Double?
        let tolerance: Double
    }

    @Test func sleepConsistencyMatchesTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<ConsistencyInput, ConsistencyExpected>.self, from: "core/sleep_consistency.json")
        #expect(fixture.cases.count >= 9)
        for item in fixture.cases {
            let actual = SleepScoring.consistency(tonight: item.input.tonight.timing, previous: item.input.previous.map(\.timing), config: config)
            guard let expected = item.expected.consistency else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let value = try #require(actual, "\(item.name)")
            #expect(close(value, expected, item.expected.tolerance), "\(item.name): \(value)")
        }
    }

    // MARK: Zones

    private struct ZoneInput: Decodable {
        let age: Int?
        let maxOverride: Double?
        let restOverride: Double?
        let observedMax: Double?
        let baselineRest: Double?
        let bpm: [Double]

        var profile: ProfileInput {
            ProfileInput(age: age, maxOverride: maxOverride, restOverride: restOverride, observedMax: observedMax, baselineRest: baselineRest)
        }
    }

    private struct ZoneExpected: Decodable {
        let maxHR: Double
        let restHR: Double
        let maxSource: String
        let zones: [Int]
        let tolerance: Double
    }

    @Test func zonesMatchTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<ZoneInput, ZoneExpected>.self, from: "core/zones.json")
        #expect(fixture.cases.count >= 8)
        for item in fixture.cases {
            let zones = item.input.profile.zones(config: config)
            #expect(close(zones.maxHR, item.expected.maxHR, item.expected.tolerance), "\(item.name): max \(zones.maxHR)")
            #expect(close(zones.restHR, item.expected.restHR, item.expected.tolerance), "\(item.name): rest \(zones.restHR)")
            #expect(zones.maxSource.rawValue == item.expected.maxSource, "\(item.name): \(zones.maxSource)")
            #expect(item.input.bpm.map(zones.zone(for:)) == item.expected.zones, "\(item.name)")
        }
    }

    // MARK: Cardio load and calibration

    private struct CardioInput: Decodable {
        struct Sample: Decodable {
            let t: Double
            let bpm: Double
        }

        let maxOverride: Double?
        let restOverride: Double?
        let sex: SexForFormulas
        let samples: [Sample]
        let start: Double
        let end: Double
        let extraLoad: Double
    }

    private struct CardioExpected: Decodable {
        let trimp: Double
        let countedMinutes: Double
        let minutesInZone: [Double]
        let strain: Double
        let tolerance: Double
    }

    private func load(_ input: CardioInput) -> CardioLoad {
        let profile = ProfileInput(age: nil, maxOverride: input.maxOverride, restOverride: input.restOverride, observedMax: nil, baselineRest: nil)
        return Cardio.load(
            input.samples.map { HeartRateSample(timestamp: Date(timeIntervalSince1970: $0.t), bpm: $0.bpm) },
            from: Date(timeIntervalSince1970: input.start),
            to: Date(timeIntervalSince1970: input.end),
            zones: profile.zones(config: config),
            sex: input.sex,
            config: config
        )
    }

    @Test func cardioLoadMatchesTheReference() throws {
        let fixture = try Fixtures.decode(FixtureFile<CardioInput, CardioExpected>.self, from: "core/cardio_load.json")
        #expect(fixture.algoVersion == config.algoVersion, "regenerate the fixtures: Tools/generate_core_fixtures.py")
        #expect(fixture.cases.count >= 11)
        for item in fixture.cases {
            let actual = load(item.input)
            let tolerance = item.expected.tolerance
            #expect(close(actual.trimp, item.expected.trimp, tolerance), "\(item.name): TRIMP \(actual.trimp)")
            #expect(close(actual.countedMinutes, item.expected.countedMinutes, tolerance), "\(item.name): minutes \(actual.countedMinutes)")
            #expect(zip(actual.minutesInZone, item.expected.minutesInZone).allSatisfy { close($0, $1, tolerance) }, "\(item.name): zones")
            let strain = Strain.score(load: actual.trimp + item.input.extraLoad, config: config)
            #expect(close(strain, item.expected.strain, tolerance), "\(item.name): strain \(strain)")
        }
    }

    /// The targets of spec §7.6 and §7.7, stated here independently of the fixture's expected values.
    @Test(arguments: [
        ("calibration: 45 minutes in zone 2 scores 10 to 12", 10.0, 12.0),
        ("calibration: a 90 minute hard session scores 15 to 17", 15.0, 17.0),
        ("calibration: a sedentary day scores 4 to 7", 4.0, 7.0),
        ("calibration: strength at low heart rate alone scores 4 to 6", 4.0, 6.0),
        ("calibration: the same session with a typical muscular load scores 9 to 12", 9.0, 12.0)
    ])
    func strainCalibrationTargetsHold(name: String, low: Double, high: Double) throws {
        let fixture = try Fixtures.decode(FixtureFile<CardioInput, CardioExpected>.self, from: "core/cardio_load.json")
        let item = try #require(fixture.cases.first { $0.name == name }, "missing calibration case \(name)")
        let strain = Strain.score(load: load(item.input).trimp + item.input.extraLoad, config: config)
        #expect((low...high).contains(strain), "\(name): \(strain)")
    }
}

@Suite struct SleepAndCardioPropertyTests {
    private let config: ScoringConfig

    init() throws {
        config = try ScoringConfig.bundled()
    }

    /// Maximum 185 and resting 55, so the reserve is 130 bpm.
    private var fixedZones: HeartRateZones {
        let profile = UserProfile(maxHeartRateOverride: 185, restingHeartRateOverride: 55)
        return HeartRateZones(profile: profile, age: nil, observedMax: nil, baselineRestHR: nil, config: config)
    }

    @Test func performanceIsAFractionOfNeedCappedAtOne() {
        #expect(SleepScoring.performance(asleepSeconds: 7 * 3600, needSeconds: 8 * 3600) == 0.875)
        #expect(SleepScoring.performance(asleepSeconds: 9 * 3600, needSeconds: 8 * 3600) == 1)
        #expect(SleepScoring.performance(asleepSeconds: 0, needSeconds: 8 * 3600) == 0)
        #expect(SleepScoring.performance(asleepSeconds: 7 * 3600, needSeconds: 0) == 0)
        #expect(SleepScoring.performance(asleepSeconds: .nan, needSeconds: 8 * 3600) == 0)
    }

    @Test func performanceZIsNeutralAtTheCenterAndClamped() {
        #expect(SleepScoring.performanceZ(config.sleep.performanceCenter, config: config) == 0)
        #expect(SleepScoring.performanceZ(1, config: config) > 1)
        #expect(SleepScoring.performanceZ(0, config: config) == -config.baseline.winsorSD)
    }

    @Test func recommendedBedtimeLeavesRoomForNeedAndLatency() {
        let wake = Date(timeIntervalSince1970: 1_796_625_000)
        let bedtime = SleepScoring.recommendedBedtime(wakeTarget: wake, needSeconds: 8 * 3600, latencySeconds: 600, config: config)
        #expect(wake.timeIntervalSince(bedtime) == 8 * 3600 + 600)
        let withDefault = SleepScoring.recommendedBedtime(wakeTarget: wake, needSeconds: 8 * 3600, latencySeconds: nil, config: config)
        #expect(wake.timeIntervalSince(withDefault) == 8 * 3600 + config.sleep.defaultLatencySeconds)
    }

    @Test func mainSleepIsTheLongestNonNap() {
        let start = Date(timeIntervalSince1970: 1_796_601_600)
        func session(hours: Double, nap: Bool) -> SleepSession {
            let end = start.addingTimeInterval(hours * 3600)
            return SleepSession(start: start, end: end, timeZoneID: "UTC", isNap: nap, stages: [
                SleepStageInterval(start: start, end: end, stage: .light)
            ])
        }
        let long = session(hours: 6.5, nap: false)
        #expect(SleepScoring.mainSleep(of: [session(hours: 2, nap: false), long, session(hours: 9, nap: true)]) == long)
        #expect(SleepScoring.mainSleep(of: [session(hours: 1, nap: true)]) == nil)
        #expect(SleepScoring.mainSleep(of: []) == nil)
    }

    @Test func sleepTimingReadsTheLocalClockOfTheSession() {
        // 2026-12-07 17:30 UTC is 23:00 in Kolkata.
        let start = Date(timeIntervalSince1970: 1_796_664_600)
        let session = SleepSession(start: start, end: start.addingTimeInterval(8 * 3600), timeZoneID: "Asia/Kolkata", stages: [])
        #expect(SleepTiming(session) == SleepTiming(startMinuteOfDay: 23 * 60, lengthMinutes: 480))
        #expect(SleepTiming(startMinuteOfDay: -60, lengthMinutes: 5000) == SleepTiming(startMinuteOfDay: 1380, lengthMinutes: 1440))
    }

    @Test func moreTimeOrHigherHeartRateNeverLowersTheLoad() {
        let start = Date(timeIntervalSince1970: 1_796_601_600)
        let zones = fixedZones
        func trimp(bpm: Double, minutes: Int) -> Double {
            let samples = (0..<minutes).map { HeartRateSample(timestamp: start.addingTimeInterval(Double($0) * 60), bpm: bpm) }
            let end = start.addingTimeInterval(Double(minutes) * 60)
            return Cardio.load(samples, from: start, to: end, zones: zones, sex: .unspecified, config: config).trimp
        }
        var previous = -1.0
        for bpm in stride(from: 50.0, through: 200, by: 5) {
            let value = trimp(bpm: bpm, minutes: 30)
            #expect(value >= previous)
            previous = value
        }
        #expect(trimp(bpm: 150, minutes: 60) > trimp(bpm: 150, minutes: 30))
        #expect(trimp(bpm: 150, minutes: 0) == 0)
    }

    @Test func zoneRangesTileTheReserve() throws {
        let zones = fixedZones
        let first = try #require(zones.range(ofZone: 1))
        let last = try #require(zones.range(ofZone: 5))
        #expect(first.lowerBound == 120)
        #expect(last.upperBound == 185)
        for zone in 1..<5 {
            #expect(zones.range(ofZone: zone)?.upperBound == zones.range(ofZone: zone + 1)?.lowerBound)
        }
        #expect(zones.range(ofZone: 0) == nil)
        #expect(zones.range(ofZone: 6) == nil)
        #expect(zones.zone(for: .nan) == 0)
    }
}
