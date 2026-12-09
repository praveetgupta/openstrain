import Foundation
import Scoring
import Testing

@Suite struct ScoringConfigTests {
    @Test func bundledConfigLoadsAndHasASemanticAlgoVersion() throws {
        let config = try ScoringConfig.bundled()
        let parts = config.algoVersion.split(separator: ".")
        #expect(parts.count == 3)
        #expect(parts.allSatisfy { Int($0) != nil })
    }

    @Test func decodeRejectsMalformedJSON() {
        #expect(throws: (any Error).self) {
            try ScoringConfig.decode(Data("{}".utf8))
        }
    }
}
