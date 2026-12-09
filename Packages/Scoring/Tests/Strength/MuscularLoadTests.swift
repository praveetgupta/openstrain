import CoreModels
import Foundation
import Scoring
import Testing

@Suite struct MuscularLoadTests {
    let config: StrengthConfig

    init() throws {
        config = try StrengthConfig.bundled()
    }

    @Test func effortNeverFallsAsRPERises() {
        let factors = stride(from: 1.0, through: 10.0, by: 0.5).map {
            StrengthEffort.factor(rpe: $0, rir: nil, config: config)
        }
        #expect(factors == factors.sorted())
        #expect(factors.allSatisfy { (0.7...1.0).contains($0) })
    }

    @Test func setsWithoutRepsOrWithBadNumbersHaveNoLoad() {
        typealias Sample = StrengthSample
        func load(_ set: WorkoutSet, _ exercise: StrengthExercise) -> Double {
            MuscularLoad.setLoad(set, exercise: exercise, bodyweightKg: 80, config: config)
        }
        #expect(load(Sample.set(Sample.plank, seconds: 60), Sample.plank) == 0)
        #expect(load(Sample.set(Sample.bench, reps: 0, kg: 80), Sample.bench) == 0)
        #expect(load(Sample.set(Sample.bench, reps: 8), Sample.bench) == 0)
        #expect(load(Sample.set(Sample.bench, reps: 8, kg: -20), Sample.bench) == 0)
    }

    @Test func sessionSumsCompletedSetsAndSaysWhatItSkipped() {
        typealias Sample = StrengthSample
        let unknown = StrengthExercise(id: "not_in_library", primaryMuscles: [.neck])
        let sets = [
            Sample.set(Sample.bench, reps: 10, kg: 40, type: .warmup),
            Sample.set(Sample.bench, reps: 8, kg: 80, rpe: 8),
            Sample.set(Sample.bench, reps: 8, kg: 80, rpe: 8),
            Sample.set(Sample.bench, reps: 8, kg: 80, rpe: 8),
            Sample.set(Sample.pullups, reps: 10, rpe: 10),
            Sample.set(Sample.pullups, reps: 10, rpe: 10),
            Sample.set(Sample.plank, seconds: 60),
            Sample.set(unknown, reps: 10, kg: 10),
            Sample.set(Sample.bench, reps: 8, kg: 80, rpe: 8, completed: false)
        ]
        let session = MuscularLoad.session(sets: sets, exercises: Sample.exercises, bodyweightKg: 80, config: config)
        #expect(isClose(session.total, 3254))
        #expect(isClose(session.perExercise["bench"] ?? 0, 1734))
        #expect(isClose(session.perExercise["pullups"] ?? 0, 1520))
        #expect(session.perExercise.count == 2)
        #expect(session.countedSets == 6)
        #expect(session.skippedSets == 2)
        #expect(!session.usedDefaultBodyweight)

        let withoutProfile = MuscularLoad.session(
            sets: sets, exercises: Sample.exercises, bodyweightKg: nil, config: config
        )
        #expect(withoutProfile.usedDefaultBodyweight)
        #expect(isClose(withoutProfile.total, 1734 + 2 * 665))

        let empty = MuscularLoad.session(sets: [], exercises: Sample.exercises, bodyweightKg: 80, config: config)
        #expect(empty.total == 0 && empty.countedSets == 0 && empty.skippedSets == 0)
    }

    @Test func trimpEquivalentIsLambdaTimesNormalisedLoadTimesReference() {
        #expect(MuscularLoad.trimpEquivalent(normalisedLoad: 1, config: config) == 60)
        #expect(MuscularLoad.trimpEquivalent(normalisedLoad: 1.5, config: config) == 90)
        #expect(MuscularLoad.trimpEquivalent(normalisedLoad: 0, config: config) == 0)
        #expect(MuscularLoad.trimpEquivalent(normalisedLoad: -1, config: config) == 0)
    }

    @Test func workoutsWithoutSetsAreEstimatedFromDurationAndHeartRate() {
        func estimate(_ minutes: Double, _ reserve: Double) -> Double {
            MuscularLoad.estimatedTrimpEquivalent(durationMinutes: minutes, averageHRReserve: reserve, config: config)
        }
        #expect(isClose(estimate(60, 0.3), 10.8))
        #expect(isClose(estimate(45, 1.4), 27))
        #expect(estimate(45, -0.2) == 0)
        #expect(estimate(-10, 0.3) == 0)
    }

    /// Spec §7.7 calibration. The Strain log mapping is lane A's (M5); these are its spec defaults.
    /// A low-heart-rate session worth 30 to 40 TRIMP is Strain 4 to 6 on its own.
    @Test(arguments: [30.0, 35, 40])
    func aTypicalStrengthSessionAtLowHeartRateLandsBetweenNineAndTwelve(cardioTRIMP: Double) {
        func strain(_ load: Double) -> Double { 21 * log(1 + load / 30) / log(1 + 700 / 30) }
        let muscular = MuscularLoad.trimpEquivalent(normalisedLoad: 1, config: config)
        #expect((4.0...6.0).contains(strain(cardioTRIMP)))
        #expect((9.0...12.0).contains(strain(cardioTRIMP + muscular)))
    }

    @Test func aVeryHeavySessionStaysOnTheScale() {
        func strain(_ load: Double) -> Double { 21 * log(1 + load / 30) / log(1 + 700 / 30) }
        let heaviest = MuscularLoad.trimpEquivalent(normalisedLoad: config.muscularLoad.maxNormalisedLoad, config: config)
        #expect(heaviest == 150)
        #expect((11.0...15.0).contains(strain(40 + heaviest)))
    }

    @Test func moreWorkNeverLowersTheLoad() {
        typealias Sample = StrengthSample
        func load(reps: Int, kg: Double, rpe: Double) -> Double {
            MuscularLoad.setLoad(
                Sample.set(Sample.bench, reps: reps, kg: kg, rpe: rpe), exercise: Sample.bench, bodyweightKg: 80,
                config: config
            )
        }
        #expect(load(reps: 9, kg: 80, rpe: 8) > load(reps: 8, kg: 80, rpe: 8))
        #expect(load(reps: 8, kg: 85, rpe: 8) > load(reps: 8, kg: 80, rpe: 8))
        #expect(load(reps: 8, kg: 80, rpe: 9) > load(reps: 8, kg: 80, rpe: 8))
    }
}
