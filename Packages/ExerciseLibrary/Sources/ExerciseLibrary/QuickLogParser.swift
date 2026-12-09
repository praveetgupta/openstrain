/// Deterministic parser for the quick-log text field: `bench 80x8x3, rdl 100x10x3`.
///
/// Exercises are separated by commas, semicolons or new lines. A part that starts with numbers
/// adds sets to the exercise before it: `bench 60x10, 80x8x3`. Set shapes are listed on `QuickLogSetReader`.
public struct QuickLogParser: Sendable {
    public enum WeightUnit: Sendable {
        case kilograms, pounds

        var inKilograms: Double {
            switch self {
            case .kilograms: 1
            case .pounds: 0.45359237
            }
        }
    }

    private let library: ExerciseLibrary
    private let defaultUnit: WeightUnit

    /// - Parameter defaultUnit: unit of a weight typed without `kg` or `lb`.
    public init(library: ExerciseLibrary, defaultUnit: WeightUnit = .kilograms) {
        self.library = library
        self.defaultUnit = defaultUnit
    }

    public func parse(_ text: String) -> QuickLogResult {
        var entries: [QuickLogEntry] = []
        var issues: [QuickLogIssue] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) {
            let segment = part.trimmingCharacters(in: .whitespaces)
            guard !segment.isEmpty else { continue }
            do {
                try parse(segment: segment, into: &entries)
            } catch QuickLogSetReader.Failure.outOfRange {
                issues.append(QuickLogIssue(text: segment, reason: .outOfRange))
            } catch SegmentFailure.missingExercise {
                issues.append(QuickLogIssue(text: segment, reason: .missingExercise))
            } catch {
                issues.append(QuickLogIssue(text: segment, reason: .unreadableSets))
            }
        }
        return QuickLogResult(entries: entries, issues: issues)
    }

    private enum SegmentFailure: Error {
        case missingExercise
    }

    private func parse(segment: String, into entries: inout [QuickLogEntry]) throws {
        let lowercased = segment.lowercased()
        let typed = lowercased.count == segment.count ? segment : lowercased
        let lexemes = QuickLogTokenizer.tokenize(lowercased)
        let split = nameEnd(in: lowercased, lexemes: lexemes)
        let rawName = String(typed.prefix(split.offset)).trimmingCharacters(in: .whitespaces)
        let setTokens = lexemes[split.lexemeIndex...].map(\.token)

        guard !rawName.isEmpty else {
            guard let previous = entries.last else { throw SegmentFailure.missingExercise }
            let sets = try readSets(setTokens, for: previous.exercise)
            entries[entries.count - 1] = QuickLogEntry(
                rawName: previous.rawName, exercise: previous.exercise, isExactMatch: previous.isExactMatch,
                sets: previous.sets + sets
            )
            return
        }
        let exact = library.exercise(named: rawName)
        let exercise = exact ?? library.search(rawName, limit: 1).first
        let sets = setTokens.isEmpty ? [] : try readSets(setTokens, for: exercise)
        entries.append(QuickLogEntry(rawName: rawName, exercise: exercise, isExactMatch: exact != nil, sets: sets))
    }

    private func readSets(_ tokens: [QuickLogToken], for exercise: LibraryExercise?) throws -> [QuickLogSet] {
        try QuickLogSetReader.read(
            tokens,
            defaultUnitInKilograms: defaultUnit.inKilograms,
            isBodyweightExercise: exercise?.isBodyweight ?? false
        )
    }

    /// Where the exercise name stops and the sets start. Names may contain digits ("3/4 Sit-Up"),
    /// so the longest prefix that is exactly a library name wins; otherwise the name ends at the first
    /// number or set keyword.
    private func nameEnd(in segment: String, lexemes: [QuickLogLexeme]) -> (offset: Int, lexemeIndex: Int) {
        let starts = lexemes.indices.filter { startsSets(lexemes[$0].token) }
        for index in starts.reversed() where index > 0 {
            let name = String(segment.prefix(lexemes[index].offset))
            if library.exercise(named: name) != nil {
                return (lexemes[index].offset, index)
            }
        }
        guard let first = starts.first else { return (segment.count, lexemes.count) }
        return (lexemes[first].offset, first)
    }

    private func startsSets(_ token: QuickLogToken) -> Bool {
        switch token {
        case .number: true
        case .word(let text):
            QuickLogSetReader.warmupWords.contains(text) || QuickLogSetReader.bodyweightWords.contains(text)
        case .times, .atSign, .plus: false
        }
    }
}
