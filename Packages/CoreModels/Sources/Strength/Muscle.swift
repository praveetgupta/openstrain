/// Fixed muscle taxonomy used by the exercise library, muscle stimulus, heatmaps and freshness.
///
/// Raw values are the stable snake_case identifiers stored in the database and in JSON fixtures.
/// Do not rename or remove a case without a storage migration.
public enum Muscle: String, CaseIterable, Codable, Hashable, Sendable {
    case chest
    case frontDelts = "front_delts"
    case sideDelts = "side_delts"
    case rearDelts = "rear_delts"
    case biceps
    case triceps
    case forearms
    /// Traps and rhomboids.
    case upperBack = "upper_back"
    case lats
    case lowerBack = "lower_back"
    case abs
    case obliques
    case glutes
    case quads
    case hamstrings
    case adductors
    case abductors
    case calves
    case neck

    /// English display name. Localisation happens in the UI layer.
    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .frontDelts: "Front delts"
        case .sideDelts: "Side delts"
        case .rearDelts: "Rear delts"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .upperBack: "Upper back"
        case .lats: "Lats"
        case .lowerBack: "Lower back"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .glutes: "Glutes"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .adductors: "Adductors"
        case .abductors: "Abductors"
        case .calves: "Calves"
        case .neck: "Neck"
        }
    }
}
