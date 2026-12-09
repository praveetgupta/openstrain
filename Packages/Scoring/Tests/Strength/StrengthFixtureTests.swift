import CoreModels
import Foundation
import Scoring
import Testing

/// Runs the language-neutral golden cases in `Tests/Fixtures/strength`.
@Suite struct StrengthFixtureTests {
    private struct Case<Input: Decodable, Expected: Decodable>: Decodable {
        let name: String
        let input: Input
        let expected: Expected
    }

    private struct File<Input: Decodable, Expected: Decodable>: Decodable {
        let algoVersion: String
        let cases: [Case<Input, Expected>]
    }

    private struct DoseInput: Decodable {
        let hoursAgo: Double
        let effectiveSets: [String: Double]
    }

    private struct Value: Decodable {
        let value: Double
        let trimpEquivalent: Double?
        let tolerance: Double
    }

    private struct SetInput: Decodable {
        let exerciseID: String?
        let setType: SetType?
        let reps: Int?
        let weightKg: Double?
        let rpe: Double?
        let rir: Int?
        let completed: Bool?

        func workoutSet(exerciseID fallback: String = "exercise") -> WorkoutSet {
            WorkoutSet(
                workoutID: StrengthSample.workoutID, exerciseID: exerciseID ?? fallback, order: 0,
                setType: setType ?? .working,
                reps: reps, weightKg: weightKg, rpe: rpe, rir: rir,
                completedAt: completed == false ? nil : StrengthSample.start
            )
        }
    }

    private struct ExerciseInput: Decodable {
        let id: String?
        let primaryMuscles: [Muscle]?
        let secondaryMuscles: [Muscle]?
        let loadCoefficient: Double?
        let isBodyweight: Bool?
        let bodyweightFactor: Double?
        let isCompound: Bool?

        var exercise: StrengthExercise {
            StrengthExercise(
                id: id ?? "exercise", primaryMuscles: primaryMuscles ?? [], secondaryMuscles: secondaryMuscles ?? [],
                loadCoefficient: loadCoefficient ?? 1, isBodyweight: isBodyweight ?? false,
                bodyweightFactor: bodyweightFactor ?? 0, isCompound: isCompound ?? true
            )
        }
    }

    let config: StrengthConfig

    init() throws {
        config = try StrengthConfig.bundled()
    }

    private func load<Input: Decodable, Expected: Decodable>(_ name: String) throws -> [Case<Input, Expected>] {
        let file: File<Input, Expected> = try Fixtures.decode(from: "strength/\(name).json")
        #expect(file.algoVersion == "0.1.0")
        #expect(!file.cases.isEmpty)
        return file.cases
    }

    @Test func effortFactor() throws {
        struct Input: Decodable {
            let rpe: Double?
            let rir: Int?
        }
        let cases: [Case<Input, Value>] = try load("effort_factor")
        for item in cases {
            let actual = StrengthEffort.factor(rpe: item.input.rpe, rir: item.input.rir, config: config)
            #expect(isClose(actual, item.expected.value, tolerance: item.expected.tolerance), "\(item.name): \(actual)")
        }
    }

    @Test func setLoad() throws {
        struct Input: Decodable {
            let exercise: ExerciseInput
            let set: SetInput
            let bodyweightKg: Double?
        }
        let cases: [Case<Input, Value>] = try load("set_load")
        for item in cases {
            let actual = MuscularLoad.setLoad(
                item.input.set.workoutSet(), exercise: item.input.exercise.exercise, bodyweightKg: item.input.bodyweightKg,
                config: config
            )
            #expect(isClose(actual, item.expected.value, tolerance: item.expected.tolerance), "\(item.name): \(actual)")
        }
    }

    @Test func normalisedLoadAndTrimpEquivalent() throws {
        struct Input: Decodable {
            let sessionLoad: Double
            let earlierSessionLoads: [Double]
        }
        let cases: [Case<Input, Value>] = try load("normalised_load")
        for item in cases {
            let normalised = MuscularLoad.normalised(
                sessionLoad: item.input.sessionLoad, earlierSessionLoads: item.input.earlierSessionLoads, config: config
            )
            let trimp = MuscularLoad.trimpEquivalent(normalisedLoad: normalised, config: config)
            #expect(isClose(normalised, item.expected.value, tolerance: item.expected.tolerance), "\(item.name): \(normalised)")
            let expectedTrimp = try #require(item.expected.trimpEquivalent)
            #expect(isClose(trimp, expectedTrimp, tolerance: 1e-6), "\(item.name): \(trimp)")
        }
    }

    @Test func effectiveSets() throws {
        struct Input: Decodable {
            let exercises: [ExerciseInput]
            let sets: [SetInput]
        }
        struct Expected: Decodable {
            let muscles: [String: Double]
            let tolerance: Double
        }
        let cases: [Case<Input, Expected>] = try load("effective_sets")
        for item in cases {
            let exercises = Dictionary(uniqueKeysWithValues: item.input.exercises.map { ($0.exercise.id, $0.exercise) })
            let actual = MuscleStimulusScoring.effectiveSets(
                sets: item.input.sets.map { $0.workoutSet() }, exercises: exercises, config: config
            )
            #expect(Set(actual.keys.map(\.rawValue)) == Set(item.expected.muscles.keys), "\(item.name)")
            for (muscle, value) in actual {
                let expected = item.expected.muscles[muscle.rawValue] ?? -1
                #expect(isClose(value, expected, tolerance: item.expected.tolerance), "\(item.name) \(muscle.rawValue): \(value)")
            }
        }
    }

    @Test func muscleFatigue() throws {
        struct Input: Decodable {
            let doses: [DoseInput]
            let recoveryPercent: Int?
        }
        struct Expected: Decodable {
            let fatigue: [String: Double]
            let tolerance: Double
        }
        let now = StrengthSample.start
        let cases: [Case<Input, Expected>] = try load("muscle_fatigue")
        for item in cases {
            let doses = try item.input.doses.map { dose in
                MuscleFreshness.Dose(
                    at: now.addingTimeInterval(-dose.hoursAgo * 3600),
                    effectiveSets: try Dictionary(uniqueKeysWithValues: dose.effectiveSets.map { key, value in
                        (try #require(Muscle(rawValue: key)), value)
                    })
                )
            }
            let actual = MuscleFreshness.fatigue(
                doses: doses, now: now, recoveryPercent: item.input.recoveryPercent, config: config
            )
            for muscle in Muscle.allCases {
                let expected = item.expected.fatigue[muscle.rawValue] ?? 0
                let value = actual[muscle] ?? -1
                #expect(isClose(value, expected, tolerance: item.expected.tolerance), "\(item.name) \(muscle.rawValue): \(value)")
            }
        }
    }

    @Test func oneRepMax() throws {
        struct Input: Decodable {
            let weightKg: Double
            let reps: Int
        }
        struct Expected: Decodable {
            let value: Double?
            let tolerance: Double
        }
        let cases: [Case<Input, Expected>] = try load("one_rep_max")
        for item in cases {
            let actual = OneRepMax.estimate(weightKg: item.input.weightKg, reps: item.input.reps, config: config)
            switch (actual, item.expected.value) {
            case let (actual?, expected?):
                #expect(isClose(actual, expected, tolerance: item.expected.tolerance), "\(item.name): \(actual)")
            case (nil, nil): break
            default: Issue.record("\(item.name): got \(String(describing: actual))")
            }
        }
    }

    @Test func progression() throws {
        struct Input: Decodable {
            let exercise: ExerciseInput
            let repRange: [Int]
            let targetSets: Int
            let recoveryPercent: Int?
            let sessions: [[SetInput]]
        }
        struct Expected: Decodable {
            let action: StrengthProgression.Action
            let weightKg: Double
            let sets: Int
        }
        let cases: [Case<Input, Expected?>] = try load("progression")
        for item in cases {
            let range = try #require(item.input.repRange.count == 2 ? item.input.repRange[0]...item.input.repRange[1] : nil)
            let plan = StrengthProgression.Plan(
                exercise: item.input.exercise.exercise, repRange: range, targetSets: item.input.targetSets
            )
            let actual = StrengthProgression.suggestion(
                for: plan,
                recentSessions: item.input.sessions.map { $0.map { $0.workoutSet() } },
                recoveryPercent: item.input.recoveryPercent,
                config: config
            )
            guard let expected = item.expected else {
                #expect(actual == nil, "\(item.name)")
                continue
            }
            let suggestion = try #require(actual, "\(item.name)")
            #expect(suggestion.action == expected.action, "\(item.name)")
            #expect(isClose(suggestion.weightKg, expected.weightKg, tolerance: 1e-9), "\(item.name): \(suggestion.weightKg)")
            #expect(suggestion.sets == expected.sets, "\(item.name)")
            #expect(suggestion.repRange == range, "\(item.name)")
        }
    }
}
