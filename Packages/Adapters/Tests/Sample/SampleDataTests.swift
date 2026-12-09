import Adapters
import CoreModels
import Foundation
import Testing

@Suite struct SampleDataTests {
    /// 2026-12-07 12:00 UTC, which is 17:30 in Kolkata.
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let kolkata = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
    private static let standard = SampleDataAdapter(endingAt: now, timeZone: kolkata).dataSet

    @Test func sameSeedGivesIdenticalDataAndAnotherSeedDoesNot() {
        let again = SampleDataAdapter(endingAt: Self.now, timeZone: Self.kolkata).dataSet
        #expect(again == Self.standard)
        let other = SampleDataAdapter(endingAt: Self.now, timeZone: Self.kolkata, seed: 7).dataSet
        #expect(other != Self.standard)
        #expect(other.sleep.count >= 120)
    }

    @Test func coversOneHundredTwentyNightsAndNothingIsInTheFuture() throws {
        let data = Self.standard
        let nights = data.sleep.filter { !$0.isNap }
        #expect(nights.count == 120)
        #expect(data.restingHeartRate.count == 120)
        #expect(data.wristTemperature.count == 120)
        #expect(Set(data.restingHeartRate.map(\.day)).count == 120)
        let lastWake = try #require(nights.last?.end)
        #expect(LocalDay(date: lastWake, timeZone: Self.kolkata) == LocalDay(year: 2026, month: 12, day: 7))
        #expect(data.heartRate.allSatisfy { $0.timestamp <= Self.now })
        #expect(data.sleep.allSatisfy { $0.end <= Self.now })
        #expect(data.workouts.allSatisfy { $0.end <= Self.now })
        #expect(data.steps.allSatisfy { $0.end <= Self.now })
    }

    @Test func nightsAreContiguousStagedAndOfPlausibleLength() {
        for night in Self.standard.sleep where !night.isNap {
            #expect(night.stages.first?.start == night.start)
            #expect(night.stages.last?.end == night.end)
            for (earlier, later) in zip(night.stages, night.stages.dropFirst()) {
                #expect(earlier.end == later.start)
                #expect(earlier.stage != later.stage)
            }
            #expect((4.5...9.3).contains(night.asleepSeconds / 3600), "asleep \(night.asleepSeconds / 3600) h")
            #expect(night.deepSeconds > 0)
            #expect(night.remSeconds > 0)
            #expect((night.efficiency ?? 0) > 0.8)
        }
        #expect(Self.standard.sleep.contains { $0.isNap })
    }

    @Test func valuesStayInPhysiologicalRanges() {
        let data = Self.standard
        #expect(data.heartRate.allSatisfy { (38...195).contains($0.bpm) })
        #expect(data.hrv.allSatisfy { $0.metric == .sdnn && (20...140).contains($0.valueMs) })
        #expect(data.restingHeartRate.allSatisfy { (44...68).contains($0.bpm) })
        #expect(data.respiratoryRate.allSatisfy { (11...19).contains($0.breathsPerMinute) })
        #expect(data.spo2.allSatisfy { (92...100).contains($0.percent) })
        #expect(data.wristTemperature.allSatisfy { (34.8...36.9).contains($0.celsius) })
        #expect(data.vo2max.allSatisfy { (38...50).contains($0.mlPerKgMin) })
        #expect(data.bodyMass.allSatisfy { (66...78).contains($0.kilograms) })
    }

    @Test func heartRateIsSortedDenseAtNightAndElevatedInWorkouts() throws {
        let data = Self.standard
        #expect(zip(data.heartRate, data.heartRate.dropFirst()).allSatisfy { $0.timestamp <= $1.timestamp })
        #expect((70_000...110_000).contains(data.heartRate.count), "\(data.heartRate.count) samples")
        let run = try #require(data.workouts.first { $0.type == .running })
        let during = data.heartRate.filter { $0.context == .workout && $0.timestamp >= run.start && $0.timestamp < run.end }
        #expect(Double(during.count) >= run.durationSeconds / 60 - 1)
        let mean = during.map(\.bpm).reduce(0, +) / Double(during.count)
        #expect(mean > 125)
        let asleep = data.heartRate.filter { $0.context == .sleep }
        #expect(asleep.map(\.bpm).reduce(0, +) / Double(asleep.count) < 66)
    }

    @Test func trainingWeekHasStrengthAndCardio() {
        let workouts = Self.standard.workouts
        let perWeek = Double(workouts.count) / (120.0 / 7.0)
        #expect((2.5...4.2).contains(perWeek), "\(perWeek) workouts per week")
        #expect(workouts.contains { $0.type == .strength })
        #expect(workouts.contains { $0.type == .running })
        #expect(workouts.allSatisfy { ($0.maxHeartRate ?? 0) >= ($0.averageHeartRate ?? 0) })
    }

    @Test func stressLinksTheSignalsSoHighRestingHeartRateMeansLowHRV() {
        let data = Self.standard
        var hrvByDay: [LocalDay: [Double]] = [:]
        for sample in data.hrv {
            hrvByDay[LocalDay(date: sample.timestamp, timeZone: Self.kolkata), default: []].append(sample.valueMs)
        }
        let pairs: [(Double, Double)] = data.restingHeartRate.compactMap { resting in
            guard let values = hrvByDay[resting.day], !values.isEmpty else { return nil }
            return (resting.bpm, values.reduce(0, +) / Double(values.count))
        }
        let meanX = pairs.map(\.0).reduce(0, +) / Double(pairs.count)
        let meanY = pairs.map(\.1).reduce(0, +) / Double(pairs.count)
        let covariance = pairs.map { ($0.0 - meanX) * ($0.1 - meanY) }.reduce(0, +)
        #expect(pairs.count > 100)
        #expect(covariance < 0)
    }

    @Test func adapterDeliversEverythingOnceThenNothing() async throws {
        let adapter = SampleDataAdapter(days: 10, endingAt: Self.now, timeZone: Self.kolkata)
        let first = try await adapter.fetch(.sleep, since: nil, until: Self.now)
        #expect(first.records.count >= 10)
        #expect(first.records.allSatisfy { $0.dataType == .sleep && $0.origin.kind == .sample })
        let second = try await adapter.fetch(.sleep, since: first.cursor, until: Self.now)
        #expect(second.records.isEmpty)
        #expect(try await adapter.fetch(.rrIntervals, since: nil, until: Self.now).records.isEmpty)
        #expect(!adapter.capabilities.supported.contains(.rrIntervals))
    }

    @Test func backfillReturnsOnlyTheRequestedWindow() async throws {
        let adapter = SampleDataAdapter(days: 10, endingAt: Self.now, timeZone: Self.kolkata)
        let from = Self.now.addingTimeInterval(-2 * 86_400)
        let batch = try await adapter.backfill(.restingHR, from: from, to: Self.now)
        #expect(batch.records.count == 2)
        #expect(batch.cursor != nil)
        #expect(try await adapter.fetch(.restingHR, since: batch.cursor, until: Self.now).records.isEmpty)
    }

    @Test func longerHistoriesScale() {
        let twoYears = SampleDataAdapter(days: 730, endingAt: Self.now, timeZone: Self.kolkata).dataSet
        #expect(twoYears.sleep.filter { !$0.isNap }.count == 730)
        #expect(twoYears.heartRate.count > 450_000)
    }
}
