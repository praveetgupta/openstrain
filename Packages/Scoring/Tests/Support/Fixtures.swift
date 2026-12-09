import Foundation

/// Loads JSON fixtures bundled from `Tests/Fixtures`. The folder is copied as is, so
/// `Fixtures.url("strength/muscular_load.json")` finds `Tests/Fixtures/strength/muscular_load.json`.
///
/// Fixtures must be loaded this way, never by source path: the test bundle runs in the Simulator.
enum Fixtures {
    struct Missing: Error, CustomStringConvertible {
        let path: String
        var description: String { "no fixture at Tests/Fixtures/\(path)" }
    }

    static func url(_ path: String) throws -> URL {
        guard let root = Bundle.module.resourceURL else { throw Missing(path: path) }
        let url = root.appendingPathComponent("Fixtures").appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Missing(path: path) }
        return url
    }

    static func data(_ path: String) throws -> Data {
        try Data(contentsOf: url(path))
    }

    static func decode<T: Decodable>(_ type: T.Type = T.self, from path: String) throws -> T {
        try JSONDecoder().decode(T.self, from: data(path))
    }
}
