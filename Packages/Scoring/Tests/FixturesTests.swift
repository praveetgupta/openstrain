import Foundation
import Testing

private struct FixtureCase: Decodable {
    let name: String
}

private struct FixtureFile: Decodable {
    let algoVersion: String
    let cases: [FixtureCase]
}

@Suite struct FixturesTests {
    @Test func fixturesAreBundledAndDecodable() throws {
        let file = try Fixtures.decode(FixtureFile.self, from: "fixture_format.json")
        #expect(file.algoVersion == "0.1.0")
        #expect(file.cases.map(\.name) == ["example"])
    }

    @Test func missingFixtureIsReportedByPath() {
        #expect(throws: Fixtures.Missing.self) {
            try Fixtures.data("strength/does_not_exist.json")
        }
    }
}
