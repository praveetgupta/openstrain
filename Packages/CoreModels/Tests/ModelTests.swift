import CoreModels
import Foundation
import Testing

@Suite struct ModelTests {
    private let origin = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
    private let now = Date(timeIntervalSince1970: 1_796_670_000)
    private let day = LocalDay(year: 2026, month: 12, day: 7)

    /// One payload per data type, so a new `DataType` case without a payload fails this test.
    private var onePayloadPerType: [NormalizedRecord.Payload] {
        [
            .heartRate(HeartRateSample(timestamp: now, bpm: 61)),
            .hrv(HRVSample(timestamp: now, valueMs: 48, metric: .sdnn)),
            .rrIntervals([RRInterval(timestamp: now, ms: 980)]),
            .restingHR(RestingHeartRate(day: day, timestamp: now, bpm: 52, method: .device)),
            .respiratoryRate(RespiratoryRateSample(timestamp: now, breathsPerMinute: 14.5)),
            .spo2(SpO2Sample(timestamp: now, percent: 97)),
            .wristTemperature(WristTemperatureSample(day: day, timestamp: now, celsius: 35.9, kind: .absolute)),
            .vo2max(VO2MaxSample(timestamp: now, mlPerKgMin: 44)),
            .steps(StepCountSample(start: now, end: now.addingTimeInterval(60), count: 80)),
            .activeEnergy(ActiveEnergySample(start: now, end: now.addingTimeInterval(60), kilocalories: 6)),
            .sleep(SleepSession(start: now, end: now.addingTimeInterval(3600), timeZoneID: "UTC", stages: [])),
            .workout(Workout(start: now, end: now.addingTimeInterval(1800), timeZoneID: "UTC", type: .running)),
            .bodyMass(BodyMassSample(timestamp: now, kilograms: 72)),
            .menstrualFlow(MenstrualFlowSample(day: day, level: .light))
        ]
    }

    @Test func everyDataTypeHasExactlyOnePayload() {
        let types = onePayloadPerType.map { NormalizedRecord(origin: origin, payload: $0).dataType }
        #expect(Set(types) == Set(DataType.allCases))
        #expect(types.count == DataType.allCases.count)
    }

    @Test func storedIdentifiersAreStable() {
        // These raw values are written to the database and to exports.
        #expect(SourceKind.appleExport.rawValue == "apple_export")
        #expect(SourceKind.whoopExport.rawValue == "whoop_export")
        #expect(SourceKind.healthConnect.rawValue == "health_connect")
        #expect(PersonalRecordKind.repsAtWeight.rawValue == "reps_at_weight")
        #expect(BaselineMetric.lnHRV.rawValue == "ln_hrv")
        #expect(RecoveryMode.allCases.map(\.rawValue) == ["full", "lite"])
        #expect(HRVMetric.allCases.map(\.rawValue) == ["sdnn", "rmssd"])
        #expect(SetType.allCases.map(\.rawValue) == ["warmup", "working", "drop", "failure", "amrap"])
    }

    @Test func dataSourceExposesTheKindOfItsOrigin() {
        let source = DataSource(origin: origin, profileID: "whoop_hk", priority: 0, connectedAt: now)
        #expect(source.kind == .healthkit)
    }

    @Test func workoutDurationAndStrengthFlag() {
        let lift = Workout(start: now, end: now.addingTimeInterval(2700), timeZoneID: "UTC", type: .strength)
        #expect(lift.durationSeconds == 2700)
        #expect(lift.type.isStrength)
        #expect(WorkoutType.functionalStrength.isStrength)
        #expect(!WorkoutType.running.isStrength)
        let reversed = Workout(start: now, end: now.addingTimeInterval(-10), timeZoneID: "UTC", type: .other)
        #expect(reversed.durationSeconds == 0)
    }

    @Test func profileAge() {
        #expect(UserProfile(birthYear: 1998).age(on: day) == 28)
        #expect(UserProfile().age(on: day) == nil)
        #expect(UserProfile(birthYear: 2030).age(on: day) == 0)
    }

    @Test func workoutSetRoundTripsThroughJSON() throws {
        let set = WorkoutSet(workoutID: UUID(), exerciseID: "Barbell_Bench_Press", order: 2, reps: 8, weightKg: 80, rpe: 8.5)
        let decoded = try JSONDecoder().decode(WorkoutSet.self, from: JSONEncoder().encode(set))
        #expect(decoded == set)
        #expect(decoded.setType == .working)
        #expect(!decoded.setType.isWarmup)
    }

    @Test func dailyMetricsStartsEmptyAndRoundTrips() throws {
        var metrics = DailyMetrics(cycleID: UUID(), computedAt: now, algoVersion: "0.1.0")
        #expect(metrics.recovery == nil)
        metrics.recovery = 64
        metrics.recoveryMode = .lite
        metrics.sourceProfileID = "whoop_hk"
        let decoded = try JSONDecoder().decode(DailyMetrics.self, from: JSONEncoder().encode(metrics))
        #expect(decoded == metrics)
    }
}
