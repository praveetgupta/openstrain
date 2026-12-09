import CoreModels
import Foundation
import Scoring
import Testing

@Suite struct MuscleFreshnessTests {
    let config: StrengthConfig
    let start = StrengthSample.start

    init() throws {
        config = try StrengthConfig.bundled()
    }

    private func after(hours: Double) -> Date {
        start.addingTimeInterval(hours * 3600)
    }

    @Test func aMuscleListedAsPrimaryAndSecondaryCountsOnce() {
        let odd = StrengthExercise(id: "odd", primaryMuscles: [.chest], secondaryMuscles: [.chest, .triceps])
        let set = StrengthSample.set(odd, reps: 8, kg: 50, rpe: 10)
        let stimulus = MuscleStimulusScoring.effectiveSets(sets: [set], exercises: ["odd": odd], config: config)
        #expect(stimulus == [.chest: 1.0, .triceps: 0.5])
    }

    @Test func unknownExercisesAndEmptyWorkoutsGiveNothing() {
        let set = StrengthSample.set(StrengthSample.bench, reps: 8, kg: 80)
        #expect(MuscleStimulusScoring.effectiveSets(sets: [set], exercises: [:], config: config).isEmpty)
        #expect(MuscleStimulusScoring.effectiveSets(sets: [], exercises: StrengthSample.exercises, config: config).isEmpty)
    }

    @Test func lowRecoverySlowsMuscleRecovery() {
        #expect(MuscleFreshness.tauHours(for: .chest, recoveryPercent: 70, config: config) == 60)
        #expect(MuscleFreshness.tauHours(for: .chest, recoveryPercent: 34, config: config) == 60)
        #expect(MuscleFreshness.tauHours(for: .chest, recoveryPercent: 33, config: config) == 72)
        #expect(isClose(MuscleFreshness.tauHours(for: .biceps, recoveryPercent: 10, config: config), 43.2))
        #expect(MuscleFreshness.tauHours(for: .biceps, recoveryPercent: nil, config: config) == 36)

        let dose = MuscleFreshness.Dose(at: start, effectiveSets: [.chest: 9])
        let low = MuscleFreshness.fatigue(doses: [dose], now: after(hours: 24), recoveryPercent: 20, config: config)
        #expect(isClose(low[.chest] ?? -1, 0.64488, tolerance: 1e-5))
    }

    @Test func dosesAddUpAreCappedAndFutureWorkoutsAreIgnored() {
        let doses = [
            MuscleFreshness.Dose(at: start, effectiveSets: [.quads: 5]),
            MuscleFreshness.Dose(at: after(hours: 24), effectiveSets: [.quads: 5]),
            MuscleFreshness.Dose(at: after(hours: 100), effectiveSets: [.quads: 30])
        ]
        let fatigue = MuscleFreshness.fatigue(doses: doses, now: after(hours: 24), recoveryPercent: 70, config: config)
        #expect(isClose(fatigue[.quads] ?? -1, (5 * exp(-0.4) + 5) / 10))

        let heavy = MuscleFreshness.Dose(at: start, effectiveSets: [.quads: 30])
        #expect(MuscleFreshness.fatigue(doses: [heavy], now: start, recoveryPercent: 70, config: config)[.quads] == 1)
    }

    @Test func everyMuscleGetsAValueBetweenZeroAndOne() {
        let dose = MuscleFreshness.Dose(at: start, effectiveSets: [.chest: 9, .neck: -3])
        let fatigue = MuscleFreshness.fatigue(doses: [dose], now: after(hours: 1), recoveryPercent: 50, config: config)
        #expect(Set(fatigue.keys) == Set(Muscle.allCases))
        #expect(fatigue.values.allSatisfy { (0...1).contains($0) })
        #expect(fatigue[.lats] == 0)
        #expect(fatigue[.neck] == 0)
        #expect(MuscleFreshness.fatigue(doses: [], now: start, recoveryPercent: nil, config: config).values.allSatisfy { $0 == 0 })
    }

    @Test func fatigueOnlyFallsWithTime() {
        let dose = MuscleFreshness.Dose(at: start, effectiveSets: [.hamstrings: 8])
        let series = stride(from: 0.0, through: 240, by: 12).map {
            MuscleFreshness.fatigue(doses: [dose], now: after(hours: $0), recoveryPercent: 60, config: config)[.hamstrings] ?? -1
        }
        #expect(series == series.sorted(by: >))
    }

    @Test(arguments: [
        (0.0, MuscleFreshnessState.fresh), (0.29, .fresh), (0.3, .recovering), (0.59, .recovering), (0.6, .fatigued),
        (1.0, .fatigued)
    ])
    func statesFollowTheThresholds(fatigue: Double, expected: MuscleFreshnessState) {
        #expect(MuscleFreshness.state(fatigue: fatigue, config: config) == expected)
    }
}
