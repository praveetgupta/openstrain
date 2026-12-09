enum QuickLogToken: Equatable {
    case number(Double)
    case word(String)
    case times
    case atSign
    case plus
}

struct QuickLogLexeme: Equatable {
    let token: QuickLogToken
    /// Offset of the token's first character in the lower-cased segment.
    let offset: Int
}

/// Splits one lower-cased segment into numbers, words and the `x`, `@`, `+` operators.
enum QuickLogTokenizer {
    /// Words that may be glued to a following `x`, as in `80kgx8` or `bwx10`.
    private static let wordsBeforeTimes: Set<String> = [
        "kg", "kgs", "lb", "lbs", "bw", "s", "sec", "secs", "min", "mins", "rep", "reps", "set", "sets"
    ]

    static func tokenize(_ segment: String) -> [QuickLogLexeme] {
        let characters = Array(segment)
        var lexemes: [QuickLogLexeme] = []
        var index = 0
        while index < characters.count {
            let start = index
            let character = characters[index]
            if character.isASCIIDigit {
                let value = scanNumber(characters, &index)
                lexemes.append(QuickLogLexeme(token: .number(value), offset: start))
                if let seconds = scanClockSeconds(characters, &index, minutes: value) {
                    lexemes[lexemes.count - 1] = QuickLogLexeme(token: .number(seconds), offset: start)
                    lexemes.append(QuickLogLexeme(token: .word("s"), offset: start))
                }
            } else if character.isASCIILetter {
                while index < characters.count, characters[index].isASCIILetter { index += 1 }
                let nextIsDigit = index < characters.count && characters[index].isASCIIDigit
                lexemes += wordLexemes(String(characters[start..<index]), offset: start, nextIsDigit: nextIsDigit)
            } else {
                index += 1
                if let token = operatorToken(character) {
                    lexemes.append(QuickLogLexeme(token: token, offset: start))
                }
            }
        }
        return lexemes
    }

    private static func scanNumber(_ characters: [Character], _ index: inout Int) -> Double {
        let start = index
        while index < characters.count, characters[index].isASCIIDigit { index += 1 }
        if index + 1 < characters.count, characters[index] == ".", characters[index + 1].isASCIIDigit {
            index += 1
            while index < characters.count, characters[index].isASCIIDigit { index += 1 }
        }
        return Double(String(characters[start..<index])) ?? 0
    }

    /// `2:30` after the minutes have been read: consumes `:30` and returns 150.
    private static func scanClockSeconds(_ characters: [Character], _ index: inout Int, minutes: Double) -> Double? {
        guard index + 2 < characters.count, characters[index] == ":",
              characters[index + 1].isASCIIDigit, characters[index + 2].isASCIIDigit else { return nil }
        let seconds = Double(String(characters[(index + 1)...(index + 2)])) ?? 0
        index += 3
        return minutes * 60 + seconds
    }

    private static func wordLexemes(_ word: String, offset: Int, nextIsDigit: Bool) -> [QuickLogLexeme] {
        if word == "x" {
            return [QuickLogLexeme(token: .times, offset: offset)]
        }
        if word == "at" {
            return [QuickLogLexeme(token: .atSign, offset: offset)]
        }
        let stem = String(word.dropLast())
        if nextIsDigit, word.hasSuffix("x"), wordsBeforeTimes.contains(stem) {
            return [
                QuickLogLexeme(token: .word(stem), offset: offset),
                QuickLogLexeme(token: .times, offset: offset + stem.count)
            ]
        }
        return [QuickLogLexeme(token: .word(word), offset: offset)]
    }

    private static func operatorToken(_ character: Character) -> QuickLogToken? {
        switch character {
        case "×", "*": .times
        case "@": .atSign
        case "+": .plus
        case "#": .word("lb")
        default: nil
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
    var isASCIILetter: Bool { ("a"..."z").contains(self) }
}
