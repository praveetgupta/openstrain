import CoreModels
import ExerciseLibrary
import Foundation
import Testing

@Suite struct ExerciseLibraryTests {
    let library: ExerciseLibrary

    init() throws {
        library = try ExerciseLibrary.bundled()
    }

    @Test func bundledLibraryLoadsWithUniqueIDsSortedByName() {
        #expect(library.exercises.count >= 800)
        #expect(Set(library.exercises.map(\.id)).count == library.exercises.count)
        let names = library.exercises.map { $0.name.lowercased() }
        #expect(names == names.sorted())
        #expect(library.source.license == "Unlicense")
        #expect(library.source.commit.count == 40)
    }

    @Test func everyMuscleHasPrimaryExercises() {
        for muscle in Muscle.allCases {
            let primary = library.exercises(targeting: muscle)
            #expect(!primary.isEmpty, "\(muscle.rawValue)")
            #expect(primary.allSatisfy { $0.primaryMuscles.contains(muscle) })
            #expect(library.exercises(targeting: muscle, includeSecondary: true).count >= primary.count)
        }
    }

    @Test func exerciseFieldsAreConsistent() {
        for exercise in library.exercises {
            #expect(!exercise.primaryMuscles.isEmpty, "\(exercise.id)")
            let muscles = exercise.primaryMuscles + exercise.secondaryMuscles
            #expect(Set(muscles).count == muscles.count, "\(exercise.id)")
            #expect((0...2).contains(exercise.loadCoefficient), "\(exercise.id)")
            #expect((0...1).contains(exercise.bodyweightFactor), "\(exercise.id)")
            #expect(exercise.isBodyweight || exercise.bodyweightFactor == 0, "\(exercise.id)")
            #expect(exercise.sourceLicense == "Unlicense", "\(exercise.id)")
            #expect(exercise.aliases.allSatisfy { $0 == ExerciseNameNormalizer.normalize($0) }, "\(exercise.id)")
        }
    }

    @Test func knownLiftsDecodeAsExpected() throws {
        let bench = try #require(library.exercise(id: "Barbell_Bench_Press_-_Medium_Grip"))
        #expect(bench.primaryMuscles == [.chest])
        #expect(bench.secondaryMuscles == [.triceps, .frontDelts])
        #expect(bench.equipment == .barbell)
        #expect(bench.mechanic == .compound)
        #expect(bench.loadCoefficient == 1.0)
        #expect(!bench.instructions.isEmpty)

        let pullups = try #require(library.exercise(id: "Pullups"))
        #expect(pullups.isBodyweight)
        #expect(pullups.bodyweightFactor == 0.95)
        #expect(pullups.equipment == .bodyOnly)

        let row = try #require(library.exercise(id: "One-Arm_Dumbbell_Row"))
        #expect(row.isUnilateral)
        #expect(library.exercise(id: "nope") == nil)
    }

    @Test(arguments: [
        ("bench", "Barbell_Bench_Press_-_Medium_Grip"),
        ("RDL", "Romanian_Deadlift"),
        ("ohp", "Standing_Military_Press"),
        ("Squat", "Barbell_Squat"),
        ("deadlift", "Barbell_Deadlift"),
        ("Pull-Ups", "Pullups"),
        ("lat pulldown", "Wide-Grip_Lat_Pulldown"),
        ("C&J", "Clean_and_Jerk"),
        ("Barbell Bench Press - Medium Grip", "Barbell_Bench_Press_-_Medium_Grip"),
        ("  romanian   deadlift ", "Romanian_Deadlift")
    ])
    func exactNameOrAliasResolves(text: String, id: String) {
        #expect(library.exercise(named: text)?.id == id)
    }

    @Test func unknownNamesDoNotResolve() {
        #expect(library.exercise(named: "underwater basket weaving") == nil)
        #expect(library.exercise(named: "") == nil)
    }

    @Test func searchRanksExactThenPrefixThenWords() {
        #expect(library.search("bench").first?.id == "Barbell_Bench_Press_-_Medium_Grip")
        #expect(library.search("curl").first?.id == "Barbell_Curl")
        #expect(library.search("romanian").first?.id == "Romanian_Deadlift")

        let pulldowns = library.search("lat pull").map(\.id)
        #expect(pulldowns.contains("Wide-Grip_Lat_Pulldown"))

        let wordOrder = library.search("press dumbbell incline").map(\.id)
        #expect(wordOrder.contains("Incline_Dumbbell_Press"))
    }

    @Test func searchHandlesEmptyUnknownAndLimit() {
        #expect(library.search("").isEmpty)
        #expect(library.search("   ").isEmpty)
        #expect(library.search("zzzz").isEmpty)
        #expect(library.search("press", limit: 5).count == 5)
        #expect(library.search("press", limit: 0).isEmpty)
        #expect(library.search("press", limit: 1000).count > 25)
    }

    @Test func rejectsUnsupportedFiles() throws {
        let muscles = Muscle.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let source = #"{"repo":"r","commit":"c","path":"p","sha256":"s","license":"Unlicense"}"#
        let exercise = #"""
        {"id":"x","name":"X","aliases":[],"equipment":null,"category":"strength","mechanic":null,"force":null,
         "level":"beginner","primary_muscles":["chest"],"secondary_muscles":[],"load_coefficient":1.0,
         "is_unilateral":false,"is_bodyweight":false,"bodyweight_factor":0.0,"source_license":"Unlicense",
         "instructions":[]}
        """#
        func file(version: Int, muscles: String, exercises: String) -> Data {
            let head = #"{"schema_version":\#(version),"source":\#(source),"#
            return Data((head + #""muscles":[\#(muscles)],"exercises":[\#(exercises)]}"#).utf8)
        }

        let valid = try ExerciseLibrary(data: file(version: 1, muscles: muscles, exercises: exercise))
        #expect(valid.exercises.map(\.id) == ["x"])
        #expect(throws: ExerciseLibraryError.unsupportedSchemaVersion(2)) {
            try ExerciseLibrary(data: file(version: 2, muscles: muscles, exercises: exercise))
        }
        #expect(throws: ExerciseLibraryError.taxonomyMismatch) {
            try ExerciseLibrary(data: file(version: 1, muscles: "\"chest\"", exercises: exercise))
        }
        #expect(throws: ExerciseLibraryError.duplicateExerciseID("x")) {
            try ExerciseLibrary(data: file(version: 1, muscles: muscles, exercises: "\(exercise),\(exercise)"))
        }
    }
}
