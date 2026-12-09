import CoreModels
import Foundation

public enum ExerciseLibraryError: Error, Equatable {
    case resourceMissing
    case unsupportedSchemaVersion(Int)
    case taxonomyMismatch
    case duplicateExerciseID(String)
}

/// The exercise database: lookup by id, exact lookup by name or alias, and ranked search.
public struct ExerciseLibrary: Sendable {
    public struct Source: Codable, Hashable, Sendable {
        public let repo: String
        public let commit: String
        public let path: String
        public let sha256: String
        public let license: String
    }

    public static let supportedSchemaVersion = 1

    public let source: Source
    /// Sorted by name.
    public let exercises: [LibraryExercise]

    private let indexByID: [String: Int]
    private let indexByName: [String: Int]
    private let searchKeys: [[String]]

    /// Decodes a library file (`schema_version`, `source`, `muscles`, `exercises`).
    public init(data: Data) throws {
        let file = try JSONDecoder().decode(LibraryFile.self, from: data)
        guard file.schemaVersion == Self.supportedSchemaVersion else {
            throw ExerciseLibraryError.unsupportedSchemaVersion(file.schemaVersion)
        }
        guard file.muscles == Muscle.allCases.map(\.rawValue) else {
            throw ExerciseLibraryError.taxonomyMismatch
        }
        var indexByID: [String: Int] = [:]
        var indexByName: [String: Int] = [:]
        var searchKeys: [[String]] = []
        for (index, exercise) in file.exercises.enumerated() {
            guard indexByID.updateValue(index, forKey: exercise.id) == nil else {
                throw ExerciseLibraryError.duplicateExerciseID(exercise.id)
            }
            let keys = [ExerciseNameNormalizer.normalize(exercise.name)] + exercise.aliases
            for key in keys where indexByName[key] == nil {
                indexByName[key] = index
            }
            searchKeys.append(keys)
        }
        self.source = file.source
        self.exercises = file.exercises
        self.indexByID = indexByID
        self.indexByName = indexByName
        self.searchKeys = searchKeys
    }

    /// The library shipped with the app. Decoding takes a few milliseconds; load once and keep it.
    public static func bundled() throws -> ExerciseLibrary {
        guard let url = Bundle.module.url(forResource: "exercises", withExtension: "json") else {
            throw ExerciseLibraryError.resourceMissing
        }
        return try ExerciseLibrary(data: Data(contentsOf: url))
    }

    public func exercise(id: String) -> LibraryExercise? {
        indexByID[id].map { exercises[$0] }
    }

    /// Exact match on a name or alias after normalisation, e.g. "RDL", "bench", "Pull-Ups".
    public func exercise(named text: String) -> LibraryExercise? {
        indexByName[ExerciseNameNormalizer.normalize(text)].map { exercises[$0] }
    }

    public func exercises(targeting muscle: Muscle, includeSecondary: Bool = false) -> [LibraryExercise] {
        exercises.filter {
            $0.primaryMuscles.contains(muscle) || (includeSecondary && $0.secondaryMuscles.contains(muscle))
        }
    }

    /// Ranked search: exact name or alias first, then names or aliases starting with the query,
    /// then exercises where every query word starts a word of the name or of one alias.
    public func search(_ query: String, limit: Int = 25) -> [LibraryExercise] {
        let normalized = ExerciseNameNormalizer.normalize(query)
        guard !normalized.isEmpty, limit > 0 else { return [] }
        let queryWords = normalized.split(separator: " ")
        var ranked: [(rank: Int, index: Int)] = []
        for (index, keys) in searchKeys.enumerated() {
            if let rank = keys.compactMap({ Self.rank(key: $0, query: normalized, queryWords: queryWords) }).min() {
                ranked.append((rank, index))
            }
        }
        ranked.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            let (left, right) = (exercises[$0.index].name, exercises[$1.index].name)
            return left.count != right.count ? left.count < right.count : $0.index < $1.index
        }
        return ranked.prefix(limit).map { exercises[$0.index] }
    }

    private static func rank(key: String, query: String, queryWords: [Substring]) -> Int? {
        if key == query { return 0 }
        if key.hasPrefix(query) { return 1 }
        let keyWords = key.split(separator: " ")
        let allWordsMatch = queryWords.allSatisfy { word in keyWords.contains { $0.hasPrefix(word) } }
        return allWordsMatch ? 2 : nil
    }
}

private struct LibraryFile: Decodable {
    let schemaVersion: Int
    let source: ExerciseLibrary.Source
    let muscles: [String]
    let exercises: [LibraryExercise]

    enum CodingKeys: String, CodingKey {
        case source, muscles, exercises
        case schemaVersion = "schema_version"
    }
}
