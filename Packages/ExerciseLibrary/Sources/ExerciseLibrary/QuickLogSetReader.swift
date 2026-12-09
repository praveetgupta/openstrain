/// Turns the tokens after an exercise name into sets.
///
/// Accepted shapes (`x`, `×` and `*` are interchangeable, spaces are optional):
/// - `80x8x3`: weight × reps × sets. `80x8`: one set.
/// - `3x8 @ 80`, `3x8 at 80kg`, `3x8 80kg`: sets × reps, then the weight.
/// - `80kg x 8 x 3`: a weight with a unit comes first, so reps × sets follow.
/// - `3 sets of 8 at 80`, `3 sets 8 reps 80kg`.
/// - Bodyweight exercises: `3x10` is sets × reps, `bw+20 x 8 x 3` adds weight.
/// - `3x60s`, `60s x 3`, `2:30`: timed sets.
/// - `rpe 8`, `rir 2`; `warmup` or `wu` marks warm-up sets.
/// - `@` without a unit is the weight in `3x8 @ 80` and an RPE in `80x8 @ 8` or `80x8x3 @ 8`. With two plain
///   numbers it is read as a weight when the first number could be a set count (a whole number up to 10),
///   so `3x12 @ 8` is 3 sets of 12 at 8 kg; type `rpe 8` to be explicit.
struct QuickLogSetReader {
    enum Failure: Error {
        case unreadable, outOfRange
    }

    private static let poundsToKilograms = 0.45359237
    private static let weightUnits: [String: Double] = [
        "kg": 1, "kgs": 1, "kilo": 1, "kilos": 1,
        "lb": poundsToKilograms, "lbs": poundsToKilograms, "pound": poundsToKilograms, "pounds": poundsToKilograms
    ]
    private static let timeUnits: [String: Double] = [
        "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
        "min": 60, "mins": 60, "minute": 60, "minutes": 60
    ]
    private static let fillerWords: Set<String> = ["of", "for", "with", "each", "per", "side"]
    static let warmupWords: Set<String> = ["warmup", "wu"]
    static let bodyweightWords: Set<String> = ["bw", "bodyweight"]

    let defaultUnitInKilograms: Double
    let isBodyweightExercise: Bool

    private var kind = QuickLogSet.Kind.working
    private var sets: Double?
    private var reps: Double?
    private var weightKg: Double?
    private var weightComesFirst = false
    private var duration: Double?
    private var rpe: Double?
    private var rir: Double?
    private var atValue: (value: Double, factor: Double?)?
    private var bare: [Double] = []

    init(defaultUnitInKilograms: Double, isBodyweightExercise: Bool) {
        self.defaultUnitInKilograms = defaultUnitInKilograms
        self.isBodyweightExercise = isBodyweightExercise
    }

    static func read(
        _ tokens: [QuickLogToken], defaultUnitInKilograms: Double, isBodyweightExercise: Bool
    ) throws -> [QuickLogSet] {
        var reader = QuickLogSetReader(
            defaultUnitInKilograms: defaultUnitInKilograms, isBodyweightExercise: isBodyweightExercise
        )
        try reader.collect(tokens)
        try reader.resolveAtValue()
        try reader.assignBareNumbers()
        return try reader.makeSets()
    }

    private mutating func collect(_ tokens: [QuickLogToken]) throws {
        var index = 0
        func number(at position: Int) -> Double? {
            guard position < tokens.count, case .number(let value) = tokens[position] else { return nil }
            return value
        }
        func word(at position: Int) -> String? {
            guard position < tokens.count, case .word(let text) = tokens[position] else { return nil }
            return text
        }
        while index < tokens.count {
            switch tokens[index] {
            case .times:
                index += 1
            case .plus:
                throw Failure.unreadable
            case .atSign:
                let valueIndex = word(at: index + 1) == "rpe" ? index + 2 : index + 1
                guard let value = number(at: valueIndex) else { throw Failure.unreadable }
                let factor = word(at: valueIndex + 1).flatMap { Self.weightUnits[$0] }
                if valueIndex == index + 2 {
                    try setOnce(&rpe, value)
                } else {
                    guard atValue == nil else { throw Failure.unreadable }
                    atValue = (value, factor)
                }
                index = valueIndex + (factor == nil ? 1 : 2)
            case .word(let text):
                index += try collectWord(text, next: number(at: index + 1), hasPlus: tokens[safe: index + 1] == .plus,
                                         added: number(at: index + 2),
                                         addedFactor: word(at: index + 3).flatMap { Self.weightUnits[$0] })
            case .number(let value):
                index += try collectNumber(value, unit: word(at: index + 1))
            }
        }
    }

    /// Returns how many tokens were consumed.
    private mutating func collectWord(
        _ text: String, next: Double?, hasPlus: Bool, added: Double?, addedFactor: Double?
    ) throws -> Int {
        if Self.warmupWords.contains(text) {
            kind = .warmup
            return 1
        }
        if Self.fillerWords.contains(text) {
            return 1
        }
        if Self.bodyweightWords.contains(text) {
            guard weightKg == nil else { throw Failure.unreadable }
            weightComesFirst = bare.isEmpty
            guard hasPlus else {
                weightKg = 0
                return 1
            }
            guard let added else { throw Failure.unreadable }
            weightKg = added * (addedFactor ?? defaultUnitInKilograms)
            return addedFactor == nil ? 3 : 4
        }
        if text == "rpe" || text == "rir" {
            guard let next else { throw Failure.unreadable }
            if text == "rpe" { try setOnce(&rpe, next) } else { try setOnce(&rir, next) }
            return 2
        }
        throw Failure.unreadable
    }

    /// Returns how many tokens were consumed.
    private mutating func collectNumber(_ value: Double, unit: String?) throws -> Int {
        if let unit, let factor = Self.weightUnits[unit] {
            guard weightKg == nil else { throw Failure.unreadable }
            weightComesFirst = bare.isEmpty
            weightKg = value * factor
            return 2
        }
        if let unit, let factor = Self.timeUnits[unit] {
            try setOnce(&duration, value * factor)
            return 2
        }
        if unit == "set" || unit == "sets" {
            try setOnce(&sets, value)
            return 2
        }
        if unit == "rep" || unit == "reps" {
            try setOnce(&reps, value)
            return 2
        }
        bare.append(value)
        return 1
    }

    private func setOnce(_ slot: inout Double?, _ value: Double) throws {
        guard slot == nil else { throw Failure.unreadable }
        slot = value
    }

    /// Decides whether `@ value` is the weight or an RPE (rules in the type's documentation).
    private mutating func resolveAtValue() throws {
        guard let atValue else { return }
        let weightIsKnown = weightKg != nil || duration != nil || bare.count == 3
        if let factor = atValue.factor {
            guard !weightIsKnown else { throw Failure.unreadable }
            weightKg = atValue.value * factor
            return
        }
        let firstCouldBeSetCount = bare.first.map { $0 <= 10 && $0 == $0.rounded() } ?? false
        let pairIsWeightAndReps = bare.count == 2 && sets == nil && reps == nil && !firstCouldBeSetCount
        if weightIsKnown || pairIsWeightAndReps || (isBodyweightExercise && atValue.value <= 10) {
            try setOnce(&rpe, atValue.value)
        } else {
            weightKg = atValue.value * defaultUnitInKilograms
        }
    }

    private mutating func assignBareNumbers() throws {
        var numbers = bare[...]
        func take(_ slot: inout Double?) {
            if slot == nil, let first = numbers.popFirst() { slot = first }
        }
        if duration != nil {
            take(&sets)
        } else if weightKg != nil {
            if numbers.count == 2, sets == nil, reps == nil, !weightComesFirst {
                take(&sets)
            }
            take(&reps)
            take(&sets)
        } else if numbers.count == 3 || (numbers.count == 2 && !isBodyweightExercise && sets == nil && reps == nil) {
            weightKg = numbers.removeFirst() * defaultUnitInKilograms
            take(&reps)
            take(&sets)
        } else if numbers.count == 2, sets == nil, reps == nil {
            take(&sets)
            take(&reps)
        } else {
            take(&reps)
            if let weight = numbers.popFirst() { weightKg = weight * defaultUnitInKilograms }
        }
        guard numbers.isEmpty, duration != nil || reps != nil else { throw Failure.unreadable }
    }

    private func makeSets() throws -> [QuickLogSet] {
        func whole(_ value: Double?, in range: ClosedRange<Int>) throws -> Int? {
            guard let value else { return nil }
            guard value == value.rounded(), range.contains(Int(value)) else { throw Failure.outOfRange }
            return Int(value)
        }
        let count = try whole(sets, in: 1...20) ?? 1
        if let weightKg, !(0...1000).contains(weightKg) { throw Failure.outOfRange }
        if let duration, !(1...86_400).contains(duration) { throw Failure.outOfRange }
        if let rpe, !(1...10).contains(rpe) || (rpe * 2).rounded() != rpe * 2 { throw Failure.outOfRange }
        let set = QuickLogSet(
            kind: kind,
            reps: try whole(reps, in: 1...999),
            weightKg: weightKg,
            durationSeconds: duration,
            rpe: rpe,
            rir: try whole(rir, in: 0...10)
        )
        return Array(repeating: set, count: count)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
