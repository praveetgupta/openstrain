import CoreModels

/// Maps free-exercise-db muscle strings onto the fixed `Muscle` taxonomy.
///
/// The dataset has one "shoulders" string and no obliques, so two strings stand for several muscles.
/// Which of them a given exercise gets is decided per exercise when the bundle is built
/// (`Tools/conversion_rules.json`); this table lists every muscle a string can turn into, most common first.
public enum MuscleMap {
    public static let datasetStrings: [String] = table.keys.sorted()

    /// Taxonomy muscles for a dataset string, most common first. Empty for a string the dataset does not use.
    public static func muscles(forDatasetString string: String) -> [Muscle] {
        table[string] ?? []
    }

    private static let table: [String: [Muscle]] = [
        "abdominals": [.abs, .obliques],
        "abductors": [.abductors],
        "adductors": [.adductors],
        "biceps": [.biceps],
        "calves": [.calves],
        "chest": [.chest],
        "forearms": [.forearms],
        "glutes": [.glutes],
        "hamstrings": [.hamstrings],
        "lats": [.lats],
        "lower back": [.lowerBack],
        "middle back": [.upperBack],
        "neck": [.neck],
        "quadriceps": [.quads],
        "shoulders": [.frontDelts, .sideDelts, .rearDelts],
        "traps": [.upperBack],
        "triceps": [.triceps]
    ]
}
