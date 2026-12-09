import CoreModels

/// One exercise of the bundled library (`Resources/exercises.json`, built by `Tools/convert_free_exercise_db.py`).
public struct LibraryExercise: Codable, Hashable, Identifiable, Sendable {
    public enum Equipment: String, Codable, CaseIterable, Sendable {
        case barbell, dumbbell, kettlebell, machine, cable, band, other
        case bodyOnly = "body_only"
        case medicineBall = "medicine_ball"
        case exerciseBall = "exercise_ball"
        case ezBar = "ez_bar"
        case foamRoller = "foam_roller"
    }

    public enum Category: String, Codable, CaseIterable, Sendable {
        case strength, powerlifting, strongman, plyometrics, cardio, stretching
        case olympicWeightlifting = "olympic_weightlifting"
    }

    public enum Mechanic: String, Codable, CaseIterable, Sendable {
        case compound, isolation
    }

    public enum Force: String, Codable, CaseIterable, Sendable {
        case push, pull, `static`
    }

    public enum Level: String, Codable, CaseIterable, Sendable {
        case beginner, intermediate, expert
    }

    /// Stable identifier (the free-exercise-db id). Logged sets reference it, so it never changes.
    public let id: String
    public let name: String
    /// Short names for the quick-log parser, already normalised (see `ExerciseNameNormalizer`).
    public let aliases: [String]
    public let equipment: Equipment?
    public let category: Category
    public let mechanic: Mechanic?
    public let force: Force?
    public let level: Level
    public let primaryMuscles: [Muscle]
    public let secondaryMuscles: [Muscle]
    /// Heuristic relative demand per logged kg × rep for muscular load (SPEC §7.7). 0 for stretching and cardio.
    public let loadCoefficient: Double
    public let isUnilateral: Bool
    /// Body weight is part of the resistance: effective weight = logged weight + body weight × `bodyweightFactor`.
    public let isBodyweight: Bool
    public let bodyweightFactor: Double
    public let sourceLicense: String
    public let instructions: [String]

    public init(
        id: String,
        name: String,
        aliases: [String] = [],
        equipment: Equipment?,
        category: Category,
        mechanic: Mechanic?,
        force: Force?,
        level: Level,
        primaryMuscles: [Muscle],
        secondaryMuscles: [Muscle] = [],
        loadCoefficient: Double,
        isUnilateral: Bool = false,
        isBodyweight: Bool = false,
        bodyweightFactor: Double = 0,
        sourceLicense: String,
        instructions: [String] = []
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.equipment = equipment
        self.category = category
        self.mechanic = mechanic
        self.force = force
        self.level = level
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.loadCoefficient = loadCoefficient
        self.isUnilateral = isUnilateral
        self.isBodyweight = isBodyweight
        self.bodyweightFactor = bodyweightFactor
        self.sourceLicense = sourceLicense
        self.instructions = instructions
    }

    enum CodingKeys: String, CodingKey {
        case id, name, aliases, equipment, category, mechanic, force, level, instructions
        case primaryMuscles = "primary_muscles"
        case secondaryMuscles = "secondary_muscles"
        case loadCoefficient = "load_coefficient"
        case isUnilateral = "is_unilateral"
        case isBodyweight = "is_bodyweight"
        case bodyweightFactor = "bodyweight_factor"
        case sourceLicense = "source_license"
    }
}
