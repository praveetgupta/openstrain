import CoreModels
import ExerciseLibrary
import Foundation
import Testing

@Suite struct MuscleMapTests {
    private struct DatasetString: Decodable {
        let count: Int
        let muscles: [Muscle]
    }

    /// Written by `Tools/convert_free_exercise_db.py`: every muscle string in the pinned dataset,
    /// how often it occurs and which taxonomy muscles the conversion rules turn it into.
    private func datasetStrings() throws -> [String: DatasetString] {
        let url = try #require(
            Bundle.module.url(forResource: "dataset_muscle_strings", withExtension: "json", subdirectory: "Fixtures")
        )
        return try JSONDecoder().decode([String: DatasetString].self, from: Data(contentsOf: url))
    }

    @Test func everyStringInTheDatasetMapsToTheMusclesTheConversionProduces() throws {
        let dataset = try datasetStrings()
        #expect(dataset.count == 17)
        for (string, entry) in dataset {
            #expect(entry.count >= 1, "\(string)")
            #expect(MuscleMap.muscles(forDatasetString: string) == entry.muscles, "\(string)")
        }
    }

    @Test func mapHasNoStringsTheDatasetDoesNotUse() throws {
        #expect(try MuscleMap.datasetStrings == datasetStrings().keys.sorted())
    }

    @Test func everyTaxonomyMuscleIsReachable() {
        let reachable = Set(MuscleMap.datasetStrings.flatMap(MuscleMap.muscles(forDatasetString:)))
        #expect(reachable == Set(Muscle.allCases))
    }

    @Test func unknownStringsMapToNothing() {
        #expect(MuscleMap.muscles(forDatasetString: "serratus").isEmpty)
        #expect(MuscleMap.muscles(forDatasetString: "").isEmpty)
    }
}
