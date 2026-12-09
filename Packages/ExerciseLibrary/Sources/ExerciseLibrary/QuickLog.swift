/// One exercise typed into the quick-log field, e.g. `bench 80x8x3`.
public struct QuickLogEntry: Equatable, Sendable {
    /// The exercise text as typed.
    public let rawName: String
    /// `nil` when nothing in the library matches; the UI then asks the user to pick an exercise.
    public let exercise: LibraryExercise?
    /// `true` when `rawName` is exactly a library name or alias, `false` when it is the best search hit.
    public let isExactMatch: Bool
    public let sets: [QuickLogSet]

    public init(rawName: String, exercise: LibraryExercise?, isExactMatch: Bool, sets: [QuickLogSet]) {
        self.rawName = rawName
        self.exercise = exercise
        self.isExactMatch = isExactMatch
        self.sets = sets
    }
}

public struct QuickLogSet: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case working, warmup
    }

    public var kind: Kind
    public var reps: Int?
    /// Logged weight in kilograms. For bodyweight exercises this is the added weight; `nil` when none was typed.
    public var weightKg: Double?
    public var durationSeconds: Double?
    public var rpe: Double?
    public var rir: Int?

    public init(
        kind: Kind = .working,
        reps: Int? = nil,
        weightKg: Double? = nil,
        durationSeconds: Double? = nil,
        rpe: Double? = nil,
        rir: Int? = nil
    ) {
        self.kind = kind
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.rpe = rpe
        self.rir = rir
    }
}

/// A comma-separated part of the input the parser could not turn into sets.
public struct QuickLogIssue: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// Sets were typed before any exercise name.
        case missingExercise
        /// The numbers do not form a set description the parser knows.
        case unreadableSets
        /// A value is outside what a set can hold (reps, sets, weight, RPE or RIR).
        case outOfRange
    }

    public let text: String
    public let reason: Reason

    public init(text: String, reason: Reason) {
        self.text = text
        self.reason = reason
    }
}

public struct QuickLogResult: Equatable, Sendable {
    public let entries: [QuickLogEntry]
    public let issues: [QuickLogIssue]

    public init(entries: [QuickLogEntry], issues: [QuickLogIssue]) {
        self.entries = entries
        self.issues = issues
    }
}
