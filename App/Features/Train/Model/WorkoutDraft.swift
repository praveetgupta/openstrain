import CoreModels
import ExerciseLibrary
import Foundation
import Scoring

/// One set while it is being logged.
struct SetDraft: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var type: SetType = .working
    var reps: Int?
    var weightKg: Double?
    var durationSeconds: Double?
    var rpe: Double?
    var completedAt: Date?

    var isCompleted: Bool { completedAt != nil }

    init(
        id: UUID = UUID(),
        type: SetType = .working,
        reps: Int? = nil,
        weightKg: Double? = nil,
        durationSeconds: Double? = nil,
        rpe: Double? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.type = type
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.rpe = rpe
        self.completedAt = completedAt
    }
}

/// One exercise of the workout in progress, with its sets and what was done last time.
struct ExerciseEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    var exerciseID: String
    var name: String
    /// `nil` for a quick-logged name the library does not know.
    var exercise: LibraryExercise?
    var sets: [SetDraft] = []
    /// Entries that share a number are done as one superset.
    var supersetGroup: Int?
    var isSkipped = false
    /// The working sets of the last session with this exercise, in the order they were done.
    var previousSets: [WorkoutSet] = []
    var repRange: ClosedRange<Int>?
    var targetSets: Int?
    var restSeconds: Double?

    init(id: UUID = UUID(), exerciseID: String, name: String, exercise: LibraryExercise?) {
        self.id = id
        self.exerciseID = exerciseID
        self.name = name
        self.exercise = exercise
    }

    var completedSets: [SetDraft] { sets.filter(\.isCompleted) }
}

extension LibraryExercise {
    /// The fields strength scoring needs.
    var strengthExercise: StrengthExercise {
        StrengthExercise(
            id: id,
            primaryMuscles: primaryMuscles,
            secondaryMuscles: secondaryMuscles,
            loadCoefficient: loadCoefficient,
            isBodyweight: isBodyweight,
            bodyweightFactor: bodyweightFactor,
            isCompound: mechanic != .isolation
        )
    }
}

/// The workout in progress as it is kept between launches, so a session survives the app being
/// closed by iOS in the middle of it (a long rest, the camera, a phone call).
///
/// Stored as JSON under one settings key. "Delete all data" removes it with everything else.
struct ActiveWorkoutDraft: Codable, Equatable, Sendable {
    static let settingKey = "train.activeWorkoutDraft"

    struct Entry: Codable, Equatable, Sendable {
        var id: UUID
        var exerciseID: String
        var name: String
        var sets: [SetDraft]
        var supersetGroup: Int?
        var isSkipped: Bool
        var previousSets: [WorkoutSet]
        var repRangeLower: Int?
        var repRangeUpper: Int?
        var targetSets: Int?
        var restSeconds: Double?
    }

    var workoutID: UUID
    var startedAt: Date
    var routineID: UUID?
    var routineName: String?
    var entries: [Entry]
    var notes: String

    var completedSetCount: Int {
        entries.filter { !$0.isSkipped }.reduce(0) { $0 + $1.sets.filter(\.isCompleted).count }
    }

    func encoded() throws -> String {
        guard let text = String(bytes: try JSONEncoder().encode(self), encoding: .utf8) else {
            throw CocoaError(.coderInvalidValue)
        }
        return text
    }

    /// `nil` for text that is not a draft this build can read; such a draft is dropped.
    static func decode(_ text: String?) -> ActiveWorkoutDraft? {
        text.flatMap { try? JSONDecoder().decode(ActiveWorkoutDraft.self, from: Data($0.utf8)) }
    }
}

extension ActiveWorkoutDraft.Entry {
    init(_ entry: ExerciseEntry) {
        self.init(
            id: entry.id, exerciseID: entry.exerciseID, name: entry.name, sets: entry.sets,
            supersetGroup: entry.supersetGroup, isSkipped: entry.isSkipped, previousSets: entry.previousSets,
            repRangeLower: entry.repRange?.lowerBound, repRangeUpper: entry.repRange?.upperBound,
            targetSets: entry.targetSets, restSeconds: entry.restSeconds
        )
    }

    /// The entry again, with its exercise looked up in the library.
    func entry(in library: ExerciseLibrary) -> ExerciseEntry {
        var entry = ExerciseEntry(id: id, exerciseID: exerciseID, name: name, exercise: library.exercise(id: exerciseID))
        entry.sets = sets
        entry.supersetGroup = supersetGroup
        entry.isSkipped = isSkipped
        entry.previousSets = previousSets
        if let repRangeLower, let repRangeUpper, repRangeLower <= repRangeUpper { entry.repRange = repRangeLower...repRangeUpper }
        entry.targetSets = targetSets
        entry.restSeconds = restSeconds
        return entry
    }
}
