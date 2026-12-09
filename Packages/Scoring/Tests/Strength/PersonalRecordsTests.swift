import CoreModels
import Foundation
import Scoring
import Testing

@Suite struct PersonalRecordsTests {
    typealias Sample = StrengthSample

    let config: StrengthConfig
    let now = StrengthSample.start

    init() throws {
        config = try StrengthConfig.bundled()
    }

    private func detect(
        _ sets: [WorkoutSet], existing: [PersonalRecord] = [], bodyweight: Double? = 80
    ) -> [PersonalRecords.Detection] {
        PersonalRecords.detect(
            in: PersonalRecords.Workout(sets: sets, endedAt: now), exercises: Sample.exercises, existing: existing,
            bodyweightKg: bodyweight, config: config
        )
    }

    private func record(_ kind: PersonalRecordKind, _ value: Double, at weight: Double? = nil) -> PersonalRecord {
        PersonalRecord(exerciseID: "bench", kind: kind, value: value, atWeightKg: weight, achievedAt: now.addingTimeInterval(-86_400))
    }

    @Test func firstWorkoutStoresABaselineForEveryKind() throws {
        let top = Sample.set(Sample.bench, reps: 5, kg: 90)
        let detections = detect([
            Sample.set(Sample.bench, reps: 10, kg: 40, type: .warmup),
            Sample.set(Sample.bench, reps: 8, kg: 80),
            Sample.set(Sample.bench, reps: 7, kg: 80),
            top
        ])
        #expect(detections.allSatisfy { $0.previousValue == nil && $0.record.exerciseID == "bench" })
        #expect(detections.allSatisfy { $0.record.achievedAt == now })
        let byKind = Dictionary(grouping: detections.map(\.record), by: \.kind)
        #expect(byKind[.weight]?.map(\.value) == [90])
        #expect(byKind[.weight]?.first?.workoutSetID == top.id)
        let e1rm = try #require(byKind[.e1rm]?.first)
        #expect(isClose(e1rm.value, 90 * (1 + 5.0 / 30)))
        #expect(e1rm.workoutSetID == top.id)
        #expect(byKind[.repsAtWeight]?.map(\.atWeightKg) == [80, 90])
        #expect(byKind[.repsAtWeight]?.map(\.value) == [8, 5])
        let volume: Double = 80 * 8 + 80 * 7 + 90 * 5
        #expect(byKind[.volumeSession]?.first?.value == volume)
        #expect(byKind[.volumeSession]?.first?.workoutSetID == nil)
        #expect(detections.count == 5)
    }

    @Test func aRecordMustBeatTheStoredOneNotEqualIt() {
        let existing = [
            record(.weight, 90), record(.e1rm, 110), record(.repsAtWeight, 8, at: 80), record(.volumeSession, 2000)
        ]
        let same = detect([Sample.set(Sample.bench, reps: 8, kg: 80), Sample.set(Sample.bench, reps: 5, kg: 90)], existing: existing)
        #expect(same.map(\.record.kind) == [.repsAtWeight])
        #expect(same.first?.record.atWeightKg == 90)
        #expect(same.first?.previousValue == nil)

        let better = detect(
            [Sample.set(Sample.bench, reps: 9, kg: 80), Sample.set(Sample.bench, reps: 6, kg: 92.5)], existing: existing
        )
        let byKind = Dictionary(uniqueKeysWithValues: better.filter { $0.previousValue != nil }.map { ($0.record.kind, $0) })
        #expect(byKind[.weight]?.record.value == 92.5)
        #expect(byKind[.weight]?.previousValue == 90)
        #expect(byKind[.e1rm]?.previousValue == 110)
        #expect(isClose(byKind[.e1rm]?.record.value ?? 0, 92.5 * 1.2))
        #expect(byKind[.repsAtWeight]?.record.value == 9)
        #expect(byKind[.repsAtWeight]?.previousValue == 8)
        #expect(byKind[.volumeSession] == nil)
    }

    @Test func otherExercisesRecordsAreNotCompared() {
        let curlRecord = PersonalRecord(exerciseID: "curl", kind: .weight, value: 500, achievedAt: now)
        let detections = detect([Sample.set(Sample.bench, reps: 5, kg: 60)], existing: [curlRecord])
        #expect(detections.contains { $0.record.kind == .weight && $0.record.value == 60 })
    }

    @Test func warmupsUnfinishedSetsTimedHoldsAndUnknownExercisesNeverCount() {
        let unknown = StrengthExercise(id: "not_in_library", primaryMuscles: [.neck])
        let detections = detect([
            Sample.set(Sample.bench, reps: 5, kg: 200, type: .warmup),
            Sample.set(Sample.bench, reps: 5, kg: 150, completed: false),
            Sample.set(Sample.plank, seconds: 120),
            Sample.set(unknown, reps: 5, kg: 50)
        ])
        #expect(detections.isEmpty)
    }

    @Test func bodyweightExercisesGetRepsAndOneRepMaxRecords() throws {
        let detections = detect([Sample.set(Sample.pullups, reps: 10), Sample.set(Sample.pullups, reps: 8)])
        let byKind = Dictionary(grouping: detections.map(\.record), by: \.kind)
        #expect(byKind[.weight] == nil)
        #expect(byKind[.volumeSession] == nil)
        #expect(byKind[.repsAtWeight]?.map(\.value) == [10])
        #expect(byKind[.repsAtWeight]?.first?.atWeightKg == 0)
        let e1rm = try #require(byKind[.e1rm]?.first)
        #expect(isClose(e1rm.value, 76 * (1 + 10.0 / 30)))

        let withoutProfile = detect([Sample.set(Sample.pullups, reps: 10)], bodyweight: nil)
        #expect(withoutProfile.map(\.record.kind) == [.repsAtWeight])

        let weighted = detect([Sample.set(Sample.pullups, reps: 5, kg: 20)])
        #expect(weighted.contains { $0.record.kind == .weight && $0.record.value == 20 })
        #expect(weighted.contains { $0.record.kind == .e1rm && isClose($0.record.value, 96 * (1 + 5.0 / 30)) })
    }

    @Test func highRepSetsSetNoOneRepMaxRecord() {
        let detections = detect([Sample.set(Sample.bench, reps: 20, kg: 40)])
        #expect(!detections.contains { $0.record.kind == .e1rm })
        #expect(detections.contains { $0.record.kind == .weight })
        #expect(detections.contains { $0.record.kind == .repsAtWeight && $0.record.value == 20 })
    }

    @Test func recordsComeOutInAStableOrder() {
        let sets = [
            Sample.set(Sample.curl, reps: 12, kg: 20), Sample.set(Sample.bench, reps: 8, kg: 80),
            Sample.set(Sample.bench, reps: 5, kg: 90)
        ]
        let first = detect(sets).map { "\($0.record.exerciseID) \($0.record.kind.rawValue) \($0.record.atWeightKg ?? -1)" }
        #expect(first == detect(sets.reversed()).map { "\($0.record.exerciseID) \($0.record.kind.rawValue) \($0.record.atWeightKg ?? -1)" })
        #expect(first.first?.hasPrefix("bench") == true)
        #expect(first.last?.hasPrefix("curl") == true)
    }

    @Test func incrementDependsOnTheExerciseClass() {
        #expect(StrengthProgression.increment(for: Sample.bench, config: config) == 2.5)
        let squat = StrengthExercise(id: "squat", primaryMuscles: [.quads], secondaryMuscles: [.glutes])
        #expect(StrengthProgression.increment(for: squat, config: config) == 5)
        let legExtension = StrengthExercise(id: "leg_extension", primaryMuscles: [.quads], isCompound: false)
        #expect(StrengthProgression.increment(for: legExtension, config: config) == 1)
        let noMuscles = StrengthExercise(id: "odd", primaryMuscles: [])
        #expect(StrengthProgression.increment(for: noMuscles, config: config) == 2.5)
    }

    @Test func brzyckiIsUsedOnlyWhenConfiguredAndUpToItsRepLimit() {
        var brzycki = config
        brzycki.progression.e1rmFormula = .brzycki
        #expect(isClose(OneRepMax.estimate(weightKg: 100, reps: 5, config: brzycki) ?? 0, 100 * 36 / 32.0))
        #expect(isClose(OneRepMax.estimate(weightKg: 100, reps: 10, config: brzycki) ?? 0, 100 * 36 / 27.0))
        #expect(isClose(OneRepMax.estimate(weightKg: 100, reps: 11, config: brzycki) ?? 0, 100 * (1 + 11.0 / 30)))
        #expect(OneRepMax.estimate(weightKg: 100, reps: 1, config: brzycki) == 100)
        #expect(OneRepMax.estimate(weightKg: 100, reps: 13, config: brzycki) == nil)
    }
}
