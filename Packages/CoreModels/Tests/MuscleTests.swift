import CoreModels
import Foundation
import Testing

@Suite struct MuscleTests {
    @Test func taxonomyHasNineteenUniqueStableIdentifiers() {
        let rawValues = Muscle.allCases.map(\.rawValue)
        #expect(rawValues.count == 19)
        #expect(Set(rawValues).count == rawValues.count)
        #expect(rawValues.allSatisfy { $0 == $0.lowercased() && !$0.contains(" ") })
    }

    @Test func rawValuesRoundTripThroughJSON() throws {
        let data = try JSONEncoder().encode(Muscle.allCases)
        let decoded = try JSONDecoder().decode([Muscle].self, from: data)
        #expect(decoded == Muscle.allCases)
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(json.contains("\"front_delts\""))
    }

    @Test func everyMuscleHasADisplayName() {
        #expect(Muscle.allCases.allSatisfy { !$0.displayName.isEmpty })
    }
}
