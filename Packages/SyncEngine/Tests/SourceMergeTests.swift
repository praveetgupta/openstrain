import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing

@Suite struct SourceMergeTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private let band = UUID()
    private let watch = UUID()
    private let phone = UUID()

    private func heartRate(_ source: UUID, second: Double, bpm: Double) -> Sourced<HeartRateSample> {
        Sourced(sourceID: source, value: HeartRateSample(timestamp: Self.now.addingTimeInterval(second), bpm: bpm))
    }

    @Test func eachMinuteComesFromTheBestSourceThatCoversIt() {
        let samples = [
            heartRate(watch, second: 0, bpm: 60), heartRate(watch, second: 30, bpm: 61),
            heartRate(band, second: 10, bpm: 70),
            heartRate(watch, second: 60, bpm: 62),
            heartRate(band, second: 130, bpm: 72), heartRate(watch, second: 150, bpm: 64),
            heartRate(phone, second: 200, bpm: 80)
        ]
        let merged = SourceMerge.timeSeries(samples, priority: [band: 0, watch: 1]) { $0.timestamp }
        // Minute 0: band wins. Minute 1: only the watch. Minute 2: band wins. Minute 3: only the unranked phone.
        #expect(merged.map(\.bpm) == [70, 62, 72, 80])
        #expect(zip(merged, merged.dropFirst()).allSatisfy { $0.timestamp <= $1.timestamp })
    }

    @Test func reorderingSourcesChangesTheWinner() {
        let samples = [heartRate(watch, second: 0, bpm: 60), heartRate(band, second: 10, bpm: 70)]
        #expect(SourceMerge.timeSeries(samples, priority: [band: 1, watch: 0]) { $0.timestamp }.map(\.bpm) == [60])
        #expect(SourceMerge.timeSeries([Sourced<HeartRateSample>](), priority: [:]) { $0.timestamp }.isEmpty)
    }

    @Test func totalsAreNeverAddedAcrossSources() {
        func steps(_ source: UUID, _ count: Double) -> Sourced<StepCountSample> {
            Sourced(sourceID: source, value: StepCountSample(start: Self.now, end: Self.now.addingTimeInterval(600), count: count))
        }
        let samples = [steps(phone, 4000), steps(phone, 1000), steps(watch, 5600)]
        #expect(SourceMerge.total(samples, priority: [watch: 1, phone: 2]) { $0.count } == 5600)
        #expect(SourceMerge.total(samples, priority: [watch: 3, phone: 2]) { $0.count } == 5000)
        #expect(SourceMerge.total([steps(phone, 900)], priority: [watch: 1]) { $0.count } == 900)
        #expect(SourceMerge.total([Sourced<StepCountSample>](), priority: [:]) { $0.count } == nil)
    }

    @Test func aSecondSourceDoesNotDoubleStrainOrSteps() async throws {
        let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        let data = SampleDataAdapter(days: 20, endingAt: Self.now, timeZone: zone).dataSet
        let config = try ScoringConfig.bundled()

        let single = try AppDatabase.inMemory()
        try await SampleDataSeeder(single).seed(data, now: Self.now)
        let alone = try await DailyScorer(single, config: config).scoreHistory(now: Self.now).days

        // The same person also carries a phone that recorded the same heart rate and steps.
        let both = try AppDatabase.inMemory()
        try await SampleDataSeeder(both).seed(data, now: Self.now)
        let origin = RecordOrigin(kind: .healthkit, sourceName: "Asha's iPhone", productType: "iPhone17,1", deviceModel: "iPhone")
        let phone = try await SourceRepository(both).resolve(origin: origin, profileID: "iphone", priority: 2, now: Self.now)
        try await SampleRepository(both).insert(data.heartRate, sourceID: phone.id)
        try await SampleRepository(both).insert(data.steps, sourceID: phone.id)
        try await SampleRepository(both).insert(data.activeEnergy, sourceID: phone.id)
        let together = try await DailyScorer(both, config: config).scoreHistory(now: Self.now).days

        #expect(together.count == alone.count)
        #expect(together.map(\.metrics.dayStrain) == alone.map(\.metrics.dayStrain))
        #expect(together.map(\.metrics.steps) == alone.map(\.metrics.steps))
        #expect(together.map(\.metrics.kilocalories) == alone.map(\.metrics.kilocalories))
        #expect(together.map(\.metrics.recovery) == alone.map(\.metrics.recovery))
    }

    @Test func daytimeHeartRateFromAnotherSourceFillsWhatThePrimaryDoesNotRecord() async throws {
        // A band that records heart rate only during sleep, plus a watch that records the day.
        let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        let data = SampleDataAdapter(days: 12, endingAt: Self.now, timeZone: zone).dataSet
        let database = try AppDatabase.inMemory()
        let sources = SourceRepository(database)
        let samples = SampleRepository(database)
        let bandOrigin = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
        let watchOrigin = RecordOrigin(kind: .healthkit, sourceName: "Watch", productType: "Watch7,5")
        let band = try await sources.resolve(origin: bandOrigin, profileID: "whoop_hk", priority: 0, now: Self.now)
        let watch = try await sources.resolve(origin: watchOrigin, profileID: "apple_watch", priority: 1, now: Self.now)
        try await samples.insert(data.heartRate.filter { $0.context == .sleep }, sourceID: band.id)
        try await samples.insert(data.restingHeartRate, sourceID: band.id)
        let first = try #require(data.sleep.first?.start)
        try await SleepRepository(database).replaceSessions(overlapping: first...Self.now, sourceID: band.id, with: data.sleep)

        let config = try ScoringConfig.bundled()
        let bandOnly = try await DailyScorer(database, config: config).scoreHistory(now: Self.now).days
        try await samples.insert(data.heartRate.filter { $0.context != .sleep }, sourceID: watch.id)
        let withWatch = try await DailyScorer(database, config: config).scoreHistory(now: Self.now).days

        #expect(bandOnly.allSatisfy { ($0.metrics.dayStrain ?? 0) < 1 })
        #expect(withWatch.dropLast().allSatisfy { ($0.metrics.dayStrain ?? 0) > 2 })
        #expect(withWatch.allSatisfy { $0.sourceID == band.id && $0.metrics.sourceProfileID == "whoop_hk" })
        #expect(withWatch.map(\.metrics.restingHeartRate) == bandOnly.map(\.metrics.restingHeartRate))
    }
}

@Suite struct WornDeviceTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)

    /// A band with sleep and overnight heart rate, and a watch (better listed priority) with its
    /// own sleep and all-day heart rate left in Apple Health.
    private func twoDevices() async throws -> (AppDatabase, band: DataSource, watch: DataSource) {
        let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        let data = SampleDataAdapter(days: 12, endingAt: Self.now, timeZone: zone).dataSet
        let database = try AppDatabase.inMemory()
        let sources = SourceRepository(database)
        let samples = SampleRepository(database)
        let bandOrigin = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
        let watchOrigin = RecordOrigin(kind: .healthkit, sourceName: "Watch", productType: "Watch7,5")
        let band = try await sources.resolve(origin: bandOrigin, profileID: "whoop_hk", priority: 3, now: Self.now)
        let watch = try await sources.resolve(origin: watchOrigin, profileID: "apple_watch", priority: 1, now: Self.now)
        let first = try #require(data.sleep.first?.start)
        try await samples.insert(data.heartRate.filter { $0.context == .sleep }, sourceID: band.id)
        try await samples.insert(data.restingHeartRate, sourceID: band.id)
        try await SleepRepository(database).replaceSessions(overlapping: first...Self.now, sourceID: band.id, with: data.sleep)
        try await samples.insert(data.heartRate, sourceID: watch.id)
        try await samples.insert(data.hrv, sourceID: watch.id)
        // The watch's copies of the nights are separate records with their own ids.
        let watchNights = data.sleep.map { night in
            SleepSession(start: night.start, end: night.end, timeZoneID: night.timeZoneID, isNap: night.isNap, stages: night.stages)
        }
        try await SleepRepository(database).replaceSessions(overlapping: first...Self.now, sourceID: watch.id, with: watchNights)
        return (database, band, watch)
    }

    @Test func theWornDeviceDrivesRecoveryAndIsTheOnlyHeartRateForStrain() async throws {
        let (database, band, watch) = try await twoDevices()
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        // Without a choice the better-listed watch wins and its daytime heart rate gives strain.
        #expect(try await scorer.primarySource()?.id == watch.id)
        let automatic = try await scorer.scoreHistory(now: Self.now).days
        #expect(automatic.dropFirst(4).allSatisfy { $0.recovery?.mode == .full })

        try await ProfileRepository(database).setSetting(DailyScorer.wornDeviceSettingKey, to: "whoop_hk")
        #expect(try await scorer.primarySource()?.id == band.id)
        let worn = try await scorer.scoreHistory(now: Self.now).days
        #expect(worn.allSatisfy { $0.sourceID == band.id && $0.metrics.sourceProfileID == "whoop_hk" })
        #expect(worn.dropFirst(4).allSatisfy { $0.recovery?.mode == .lite })
        // The watch's daytime heart rate is not mixed in: the band recorded none, so strain is near zero.
        #expect(worn.allSatisfy { ($0.metrics.dayStrain ?? 0) < 1 })
        #expect(automatic.dropLast().allSatisfy { ($0.metrics.dayStrain ?? 0) > 2 })
    }

    @Test func anExplicitRecoverySourceStillWinsAndAnUnknownDeviceChangesNothing() async throws {
        let (database, band, watch) = try await twoDevices()
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled())
        let settings = ProfileRepository(database)
        try await settings.setSetting(DailyScorer.wornDeviceSettingKey, to: "whoop_hk")
        try await settings.setSetting(DailyScorer.primarySourceSettingKey, to: watch.id.uuidString)
        #expect(try await scorer.primarySource()?.id == watch.id)

        try await settings.setSetting(DailyScorer.primarySourceSettingKey, to: nil)
        try await settings.setSetting(DailyScorer.wornDeviceSettingKey, to: "garmin_cirqa")
        #expect(try await scorer.primarySource()?.id == watch.id)
        #expect(band.priority > watch.priority)
        #expect(try await scorer.scoreHistory(now: Self.now).days.dropLast().allSatisfy { ($0.metrics.dayStrain ?? 0) > 2 })
    }
}
