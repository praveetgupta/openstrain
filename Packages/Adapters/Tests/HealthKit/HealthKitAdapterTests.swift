import Adapters
import CoreModels
import Foundation
import Testing

/// An in-memory stand-in for Apple Health. The anchor is the number of samples already handed out.
private final class FakeHealthStore: HealthStoreProviding, @unchecked Sendable {
    var available = true
    var samples: [HealthSample] = []
    var deleted: [String] = []
    var requested: (types: Set<DataType>, write: Bool)?
    var saved: [(start: Date, end: Date, kilocalories: Double?)] = []

    func isHealthDataAvailable() -> Bool { available }

    func requestAuthorization(read types: Set<DataType>, writeWorkouts: Bool) async throws {
        requested = (types, writeWorkouts)
    }

    func changes(of type: DataType, since anchor: Data?, from: Date?) async throws -> HealthChanges {
        let ofType = samples.filter { sample in
            sample.dataType == type && sample.start >= (from ?? .distantPast)
        }
        let already = anchor.flatMap { String(data: $0, encoding: .utf8) }.flatMap(Int.init) ?? 0
        let removed = anchor == nil ? [] : deleted
        return HealthChanges(added: Array(ofType.dropFirst(already)), deletedIDs: removed, anchor: Data(String(ofType.count).utf8))
    }

    func samples(of type: DataType, from: Date, to: Date) async throws -> [HealthSample] {
        samples.filter { $0.dataType == type && $0.end > from && $0.start < to }.sorted { $0.start < $1.start }
    }

    func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String {
        saved.append((start, end, kilocalories))
        return "saved-\(saved.count)"
    }
}

@Suite struct HealthKitAdapterTests {
    /// 2026-12-07 00:00 UTC, 05:30 in Kolkata.
    private static let midnight = Date(timeIntervalSince1970: 1_796_601_600)
    private static let kolkata = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
    private static let watch = HKSourceInfo(sourceName: "Asha's Apple Watch", productType: "Watch7,5", deviceManufacturer: "Apple Inc.", deviceModel: "Watch")
    private static let band = HKSourceInfo(sourceName: "WHOOP", bundleIdentifier: "com.example.band")

    private func at(_ minutes: Double) -> Date { Self.midnight.addingTimeInterval(minutes * 60) }

    private func sample(_ type: DataType, _ id: String, at minute: Double, value: Double, source: HKSourceInfo = watch, minutes: Double = 0) -> HealthSample {
        HealthSample(id: id, dataType: type, start: at(minute), end: at(minute + minutes), source: source, value: value)
    }

    private func stage(_ id: String, _ from: Double, _ to: Double, _ stage: SleepStage, source: HKSourceInfo = watch) -> HealthSample {
        HealthSample(id: id, dataType: .sleep, start: at(from), end: at(to), source: source, sleepStage: stage)
    }

    private func adapter(_ store: FakeHealthStore) -> HealthKitAdapter {
        HealthKitAdapter(store: store, timeZone: { Self.kolkata })
    }

    @Test func quantitiesBecomeRecordsTaggedWithTheirSource() async throws {
        let store = FakeHealthStore()
        store.samples = [
            sample(.heartRate, "a", at: 1, value: 61),
            sample(.heartRate, "b", at: 2, value: 64, source: Self.band),
            sample(.heartRate, "c", at: 3, value: .nan)
        ]
        let batch = try await adapter(store).fetch(.heartRate, since: nil, until: at(10))
        #expect(batch.records.count == 2)
        #expect(batch.records.map(\.externalID) == ["a", "b"])
        #expect(batch.records.map(\.origin.sourceName) == ["Asha's Apple Watch", "WHOOP"])
        #expect(batch.records.allSatisfy { $0.origin.kind == .healthkit && $0.dataType == .heartRate })
        #expect(batch.records.first?.payload == .heartRate(HeartRateSample(timestamp: at(1), bpm: 61)))
    }

    @Test func everyQuantityTypeMapsToItsPayload() async throws {
        let store = FakeHealthStore()
        store.samples = [
            sample(.hrv, "1", at: 0, value: 48),
            sample(.restingHR, "2", at: 0, value: 52),
            sample(.respiratoryRate, "3", at: 0, value: 14.5),
            sample(.spo2, "4", at: 0, value: 97),
            sample(.wristTemperature, "5", at: -400, value: 35.9, minutes: 400),
            sample(.vo2max, "6", at: 0, value: 44),
            sample(.steps, "7", at: 0, value: 120, minutes: 10),
            sample(.activeEnergy, "8", at: 0, value: 9.5, minutes: 10),
            sample(.bodyMass, "9", at: 0, value: 72)
        ]
        var payloads: [DataType: NormalizedRecord.Payload] = [:]
        for type in store.samples.map(\.dataType) {
            payloads[type] = try await adapter(store).fetch(type, since: nil, until: at(10)).records.first?.payload
        }
        // Midnight UTC is already 7 December in Kolkata; the temperature night ends there too.
        let day = LocalDay(year: 2026, month: 12, day: 7)
        #expect(payloads[.hrv] == .hrv(HRVSample(timestamp: at(0), valueMs: 48, metric: .sdnn)))
        #expect(payloads[.restingHR] == .restingHR(RestingHeartRate(day: day, timestamp: at(0), bpm: 52, method: .device)))
        #expect(payloads[.respiratoryRate] == .respiratoryRate(RespiratoryRateSample(timestamp: at(0), breathsPerMinute: 14.5)))
        #expect(payloads[.spo2] == .spo2(SpO2Sample(timestamp: at(0), percent: 97)))
        #expect(payloads[.wristTemperature] == .wristTemperature(WristTemperatureSample(day: day, timestamp: at(0), celsius: 35.9, kind: .absolute)))
        #expect(payloads[.vo2max] == .vo2max(VO2MaxSample(timestamp: at(0), mlPerKgMin: 44)))
        #expect(payloads[.steps] == .steps(StepCountSample(start: at(0), end: at(10), count: 120)))
        #expect(payloads[.activeEnergy] == .activeEnergy(ActiveEnergySample(start: at(0), end: at(10), kilocalories: 9.5)))
        #expect(payloads[.bodyMass] == .bodyMass(BodyMassSample(timestamp: at(0), kilograms: 72)))
    }

    @Test func theCursorResumesWhereTheLastFetchStoppedAndReportsDeletions() async throws {
        let store = FakeHealthStore()
        store.samples = [sample(.heartRate, "a", at: 1, value: 61), sample(.heartRate, "b", at: 2, value: 62)]
        let first = try await adapter(store).fetch(.heartRate, since: nil, until: at(10))
        #expect(first.records.count == 2)
        #expect(first.deletedExternalIDs.isEmpty)

        store.samples.append(sample(.heartRate, "c", at: 3, value: 63))
        store.deleted = ["a"]
        let second = try await adapter(store).fetch(.heartRate, since: first.cursor, until: at(10))
        #expect(second.records.map(\.externalID) == ["c"])
        #expect(second.deletedExternalIDs == ["a"])

        let third = try await adapter(store).fetch(.heartRate, since: second.cursor, until: at(10))
        #expect(third.records.isEmpty)
    }

    @Test func backfillStartsAtTheGivenDateAndReturnsAnAnchorToContinueFrom() async throws {
        let store = FakeHealthStore()
        store.samples = (0..<5).map { sample(.heartRate, "h\($0)", at: Double($0) * 1440, value: 60) }
        let batch = try await adapter(store).backfill(.heartRate, from: at(2 * 1440), to: at(10 * 1440))
        #expect(batch.records.map(\.externalID) == ["h2", "h3", "h4"])
        #expect(batch.cursor != nil)
    }

    @Test func sleepStagesBecomeWholeSessionsPerSourceWithNapsMarked() async throws {
        let store = FakeHealthStore()
        // Night in Kolkata: 23:00 to 06:30 local is 17:30 to 01:00 UTC, i.e. minutes -390 to 60.
        store.samples = [
            stage("s1", -390, -380, .awake),
            stage("s2", -380, -200, .light),
            stage("s3", -200, -120, .deep),
            stage("s4", -120, 60, .rem),
            // A 25-minute nap at 15:00 local (09:30 UTC = minute 570).
            stage("n1", 570, 595, .light),
            // The band recorded the same night as one block.
            stage("w1", -385, 55, .asleepUnspecified, source: Self.band)
        ]
        let batch = try await adapter(store).fetch(.sleep, since: nil, until: at(700))
        let sessions: [(String?, SleepSession)] = batch.records.compactMap { record in
            if case .sleep(let session) = record.payload { return (record.origin.sourceName, session) }
            return nil
        }
        #expect(sessions.count == 3)
        let watchNight = try #require(sessions.first { $0.0 == "Asha's Apple Watch" && !$0.1.isNap }?.1)
        #expect(watchNight.start == at(-390))
        #expect(watchNight.end == at(60))
        #expect(watchNight.stages.count == 4)
        #expect(watchNight.asleepSeconds == 440 * 60)
        #expect(watchNight.timeZoneID == "Asia/Kolkata")
        let nap = try #require(sessions.first { $0.1.isNap }?.1)
        #expect(nap.asleepSeconds == 25 * 60)
        let bandNight = try #require(sessions.first { $0.0 == "WHOOP" }?.1)
        #expect(!bandNight.isNap)
        #expect(bandNight.asleepSeconds == 440 * 60)
    }

    @Test func aNewStageSampleReturnsTheWholeNightAgain() async throws {
        let store = FakeHealthStore()
        store.samples = [stage("s1", -380, -200, .light), stage("s2", -200, -100, .deep)]
        let first = try await adapter(store).fetch(.sleep, since: nil, until: at(0))
        store.samples.append(stage("s3", -100, 60, .rem))
        let second = try await adapter(store).fetch(.sleep, since: first.cursor, until: at(100))
        guard case .sleep(let session) = second.records.first?.payload else {
            Issue.record("expected one sleep session")
            return
        }
        #expect(second.records.count == 1)
        #expect(session.stages.count == 3)
        #expect(session.end == at(60))
        #expect(try await adapter(store).fetch(.sleep, since: second.cursor, until: at(100)).records.isEmpty)
    }

    @Test func heartbeatSeriesBecomeIntervalsAndGapsAreSkipped() async throws {
        let store = FakeHealthStore()
        let beats = [0.0, 1.0, 2.02, 5.0, 5.98].enumerated().map { HealthSample.Beat(offset: $0.element, precededByGap: $0.offset == 3) }
        store.samples = [HealthSample(id: "r", dataType: .rrIntervals, start: at(0), end: at(1), source: Self.watch, beats: beats)]
        let batch = try await adapter(store).fetch(.rrIntervals, since: nil, until: at(10))
        guard case .rrIntervals(let intervals) = batch.records.first?.payload else {
            Issue.record("expected RR intervals")
            return
        }
        #expect(intervals.map { ($0.ms).rounded() } == [1000, 1020, 980])
        #expect(intervals.last?.timestamp == at(0).addingTimeInterval(5.98))
    }

    @Test func workoutsCarryTypeEnergyAndHeartRate() async throws {
        let store = FakeHealthStore()
        let details = HealthSample.WorkoutDetails(type: .running, kilocalories: 410, distanceMeters: 7000, averageHeartRate: 148, maxHeartRate: 171)
        store.samples = [HealthSample(id: "w", dataType: .workouts, start: at(60), end: at(100), source: Self.watch, workout: details)]
        let record = try #require(try await adapter(store).fetch(.workouts, since: nil, until: at(200)).records.first)
        guard case .workout(let workout) = record.payload else {
            Issue.record("expected a workout")
            return
        }
        #expect(record.externalID == "w")
        #expect(workout.type == .running)
        #expect(workout.durationSeconds == 2400)
        #expect(workout.kilocalories == 410)
        #expect(workout.maxHeartRate == 171)
        #expect(workout.timeZoneID == "Asia/Kolkata")
    }

    @Test func unavailableHealthDataAndUnreadTypesAreErrors() async throws {
        let store = FakeHealthStore()
        await #expect(throws: AdapterError.unsupported(.menstrualFlow)) {
            try await adapter(store).fetch(.menstrualFlow, since: nil, until: at(0))
        }
        store.available = false
        #expect(await adapter(store).isAvailable() == false)
        await #expect(throws: AdapterError.unavailable) {
            try await adapter(store).fetch(.heartRate, since: nil, until: at(0))
        }
        await #expect(throws: AdapterError.unavailable) {
            try await adapter(store).requestAuthorization(for: HealthKitAdapter.readTypes)
        }
        #expect(try await adapter(store).saveStrengthWorkout(start: at(0), end: at(50), kilocalories: 300) == nil)
    }

    @Test func authorizationAsksOnlyForReadTypesAndForWorkoutWrites() async throws {
        let store = FakeHealthStore()
        try await adapter(store).requestAuthorization(for: Set(DataType.allCases))
        #expect(store.requested?.types == HealthKitAdapter.readTypes)
        #expect(store.requested?.write == true)
        #expect(!HealthKitAdapter.readTypes.contains(.menstrualFlow))
    }

    @Test func strengthWorkoutsAreSavedAndTheirIdentifierReturned() async throws {
        let store = FakeHealthStore()
        let id = try await adapter(store).saveStrengthWorkout(start: at(0), end: at(55), kilocalories: 310)
        #expect(id == "saved-1")
        #expect(store.saved.first?.kilocalories == 310)
        #expect(try await adapter(store).saveStrengthWorkout(start: at(55), end: at(0), kilocalories: nil) == nil)
    }
}

@Suite struct OwnSamplesTests {
    private static let midnight = Date(timeIntervalSince1970: 1_796_601_600)
    private static let own = HKSourceInfo(sourceName: "OpenStrain", bundleIdentifier: "com.example.openstrain")
    private static let watch = HKSourceInfo(sourceName: "Watch", bundleIdentifier: "com.apple.health.EXAMPLE", productType: "Watch7,5")
    private static let ownWatch = HKSourceInfo(sourceName: "OpenStrain", bundleIdentifier: "com.example.openstrain.watchkitapp")
    /// Another app whose identifier merely starts with the same letters.
    private static let lookalike = HKSourceInfo(sourceName: "Other", bundleIdentifier: "com.example.openstrainer")

    private func at(_ minutes: Double) -> Date { Self.midnight.addingTimeInterval(minutes * 60) }

    @Test func whatTheAppWroteToHealthIsNotReadBack() async throws {
        let store = FakeHealthStore()
        let strength = HealthSample.WorkoutDetails(type: .strength, kilocalories: 300)
        let run = HealthSample.WorkoutDetails(type: .running, kilocalories: 400)
        store.samples = [
            HealthSample(id: "ours", dataType: .workouts, start: at(0), end: at(50), source: Self.own, workout: strength),
            HealthSample(id: "theirs", dataType: .workouts, start: at(100), end: at(140), source: Self.watch, workout: run),
            HealthSample(id: "our-watch", dataType: .workouts, start: at(200), end: at(250), source: Self.ownWatch, workout: strength),
            HealthSample(id: "lookalike", dataType: .workouts, start: at(300), end: at(350), source: Self.lookalike, workout: run),
            HealthSample(id: "e-ours", dataType: .activeEnergy, start: at(0), end: at(50), source: Self.own, value: 300),
            HealthSample(id: "e-theirs", dataType: .activeEnergy, start: at(100), end: at(140), source: Self.watch, value: 400)
        ]
        let adapter = HealthKitAdapter(store: store, ownBundleIdentifier: "com.example.openstrain", timeZone: { .gmt })
        #expect(try await adapter.fetch(.workouts, since: nil, until: at(400)).records.map(\.externalID) == ["theirs", "lookalike"])
        #expect(try await adapter.fetch(.activeEnergy, since: nil, until: at(200)).records.map(\.externalID) == ["e-theirs"])

        // Without the identifier (tests, previews) nothing is filtered.
        let unfiltered = HealthKitAdapter(store: store, timeZone: { .gmt })
        #expect(try await unfiltered.fetch(.workouts, since: nil, until: at(400)).records.count == 4)
    }
}
