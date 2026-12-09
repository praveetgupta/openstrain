import ExerciseLibrary
import Testing

@Suite struct ExerciseNameNormalizerTests {
    @Test(arguments: [
        ("Barbell Bench Press - Medium Grip", "barbell bench press medium grip"),
        ("Pull-Ups", "pull ups"),
        ("  RDL  ", "rdl"),
        ("C&J", "c&j"),
        ("3/4 Sit-Up", "3/4 sit up"),
        ("Landmine 180's", "landmine 180 s"),
        ("Hyperextensions (Back Extensions)", "hyperextensions back extensions"),
        ("t-bar\trow", "t bar row"),
        ("Développé", "d velopp"),
        ("", ""),
        ("--", "")
    ])
    func normalizes(input: String, expected: String) {
        #expect(ExerciseNameNormalizer.normalize(input) == expected)
    }
}
