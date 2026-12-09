/// Normalises exercise names, aliases and search text so they compare equal:
/// lower case, hyphens and punctuation become spaces (`&`, `/` and `+` are kept), whitespace is collapsed.
/// Must stay identical to `normalise_alias` in `Tools/convert_free_exercise_db.py`.
public enum ExerciseNameNormalizer {
    public static func normalize(_ text: String) -> String {
        var words: [Substring] = []
        var current = ""
        for scalar in text.lowercased().unicodeScalars {
            if isKept(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(Substring(current))
                current = ""
            }
        }
        if !current.isEmpty {
            words.append(Substring(current))
        }
        return words.joined(separator: " ")
    }

    private static func isKept(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "0"..."9", "&", "/", "+": true
        default: false
        }
    }
}
