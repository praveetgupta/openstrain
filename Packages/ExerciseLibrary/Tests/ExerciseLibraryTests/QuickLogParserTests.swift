import ExerciseLibrary
import Testing

@Suite struct QuickLogParserTests {
    static let bench = "Barbell_Bench_Press_-_Medium_Grip"
    static let poundsToKilograms = 0.45359237

    let parser: QuickLogParser
    let poundsParser: QuickLogParser

    init() throws {
        let library = try ExerciseLibrary.bundled()
        parser = QuickLogParser(library: library)
        poundsParser = QuickLogParser(library: library, defaultUnit: .pounds)
    }

    struct Phrasing: Sendable, CustomTestStringConvertible {
        let text: String
        let exerciseID: String
        let count: Int
        let set: QuickLogSet

        init(_ text: String, _ exerciseID: String, sets count: Int, _ set: QuickLogSet) {
            self.text = text
            self.exerciseID = exerciseID
            self.count = count
            self.set = set
        }

        var testDescription: String { text }
    }

    static let phrasings: [Phrasing] = [
        Phrasing("bench 80x8x3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("Bench 80 x 8 x 3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80×8×3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80*8*3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("BENCH 80X8X3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80x8", bench, sets: 1, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 82.5x5x2", bench, sets: 2, QuickLogSet(reps: 5, weightKg: 82.5)),
        Phrasing("bench 80kg x 8 x 3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80kgx8x3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80 kg 8x3", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3x8 @ 80", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3x8@80kg", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3x8 at 80", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3x8 80kg", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3 sets of 8 at 80", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3 sets 8 reps 80kg", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 3 sets x 8 reps @ 80 kg", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 8 reps 80kg", bench, sets: 1, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("bench 80x8x3 rpe 8", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80, rpe: 8)),
        Phrasing("bench 80x8x3 @8", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80, rpe: 8)),
        Phrasing("bench 80x8 @ 8.5", bench, sets: 1, QuickLogSet(reps: 8, weightKg: 80, rpe: 8.5)),
        Phrasing("bench 80x8x3 @rpe 9", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80, rpe: 9)),
        Phrasing("bench 80x8x3 rpe8 rir 2", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80, rpe: 8, rir: 2)),
        Phrasing("bench 3x8 @ 80 rpe 7.5", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80, rpe: 7.5)),
        Phrasing("bench warmup 40x10", bench, sets: 1, QuickLogSet(kind: .warmup, reps: 10, weightKg: 40)),
        Phrasing("bench wu 40x10x2", bench, sets: 2, QuickLogSet(kind: .warmup, reps: 10, weightKg: 40)),
        Phrasing("bench 225lb x 5", bench, sets: 1, QuickLogSet(reps: 5, weightKg: 225 * poundsToKilograms)),
        Phrasing("bench 225 lbs x 5 x 3", bench, sets: 3, QuickLogSet(reps: 5, weightKg: 225 * poundsToKilograms)),
        Phrasing("bench 225#x5", bench, sets: 1, QuickLogSet(reps: 5, weightKg: 225 * poundsToKilograms)),
        Phrasing("bench press 80x8x3.", bench, sets: 3, QuickLogSet(reps: 8, weightKg: 80)),
        Phrasing("rdl 100x10x3", "Romanian_Deadlift", sets: 3, QuickLogSet(reps: 10, weightKg: 100)),
        Phrasing("Romanian Deadlift 100x10x3", "Romanian_Deadlift", sets: 3, QuickLogSet(reps: 10, weightKg: 100)),
        Phrasing("ohp 5x5 @ 50", "Standing_Military_Press", sets: 5, QuickLogSet(reps: 5, weightKg: 50)),
        Phrasing("lateral raise 3x12 @ 8", "Side_Lateral_Raise", sets: 3, QuickLogSet(reps: 12, weightKg: 8)),
        Phrasing("pull ups 3x10", "Pullups", sets: 3, QuickLogSet(reps: 10)),
        Phrasing("pullups 10", "Pullups", sets: 1, QuickLogSet(reps: 10)),
        Phrasing("pull-ups 3x10 @ 8", "Pullups", sets: 3, QuickLogSet(reps: 10, rpe: 8)),
        Phrasing("pullups 3x8 @ 20", "Pullups", sets: 3, QuickLogSet(reps: 8, weightKg: 20)),
        Phrasing("pullups bw x 10 x 3", "Pullups", sets: 3, QuickLogSet(reps: 10, weightKg: 0)),
        Phrasing("pullups bwx10x3", "Pullups", sets: 3, QuickLogSet(reps: 10, weightKg: 0)),
        Phrasing("dips bw+20 x 8 x 3", "Dips_-_Chest_Version", sets: 3, QuickLogSet(reps: 8, weightKg: 20)),
        Phrasing("dips 3x8 bw+20kg", "Dips_-_Chest_Version", sets: 3, QuickLogSet(reps: 8, weightKg: 20)),
        Phrasing("dips 20kg x 8 x 3", "Dips_-_Chest_Version", sets: 3, QuickLogSet(reps: 8, weightKg: 20)),
        Phrasing("plank 3x60s", "Plank", sets: 3, QuickLogSet(durationSeconds: 60)),
        Phrasing("plank 60s x 3", "Plank", sets: 3, QuickLogSet(durationSeconds: 60)),
        Phrasing("plank 60 sec", "Plank", sets: 1, QuickLogSet(durationSeconds: 60)),
        Phrasing("plank 2 min x 2", "Plank", sets: 2, QuickLogSet(durationSeconds: 120)),
        Phrasing("plank 2:30", "Plank", sets: 1, QuickLogSet(durationSeconds: 150)),
        Phrasing("3/4 sit-up 3x15", "3_4_Sit-Up", sets: 3, QuickLogSet(reps: 15)),
        Phrasing("c&j 60x2x5", "Clean_and_Jerk", sets: 5, QuickLogSet(reps: 2, weightKg: 60))
    ]

    @Test(arguments: phrasings)
    func parsesOnePhrasing(_ phrasing: Phrasing) throws {
        let result = parser.parse(phrasing.text)
        #expect(result.issues.isEmpty)
        let entry = try #require(result.entries.first)
        #expect(result.entries.count == 1)
        #expect(entry.exercise?.id == phrasing.exerciseID)
        #expect(entry.sets.count == phrasing.count)
        for set in entry.sets {
            #expect(set.kind == phrasing.set.kind)
            #expect(set.reps == phrasing.set.reps)
            #expect(set.durationSeconds == phrasing.set.durationSeconds)
            #expect(set.rpe == phrasing.set.rpe)
            #expect(set.rir == phrasing.set.rir)
            switch (set.weightKg, phrasing.set.weightKg) {
            case let (actual?, expected?): #expect(abs(actual - expected) < 1e-9)
            case (nil, nil): break
            default: Issue.record("weight \(String(describing: set.weightKg)) for \(phrasing.text)")
            }
        }
    }

    @Test func thereAreAtLeastThirtyPhrasings() {
        #expect(Self.phrasings.count >= 30)
        #expect(Set(Self.phrasings.map(\.text)).count == Self.phrasings.count)
    }

    @Test func specExampleGivesTwoExercisesWithThreeSetsEach() {
        let result = parser.parse("bench 80x8x3, rdl 100x10x3")
        #expect(result.issues.isEmpty)
        #expect(result.entries.map { $0.exercise?.id } == [Self.bench, "Romanian_Deadlift"])
        #expect(result.entries.map(\.rawName) == ["bench", "rdl"])
        #expect(result.entries.allSatisfy { $0.isExactMatch && $0.sets.count == 3 })
        #expect(result.entries[1].sets[0] == QuickLogSet(reps: 10, weightKg: 100))
    }

    @Test func semicolonsAndNewLinesSeparateExercises() {
        let result = parser.parse("squat 100x5x5; ohp 50x5x3\nrdl 100x8\n\n")
        #expect(result.issues.isEmpty)
        let ids = result.entries.map { $0.exercise?.id }
        #expect(ids == ["Barbell_Squat", "Standing_Military_Press", "Romanian_Deadlift"])
        #expect(result.entries.map(\.sets.count) == [5, 3, 1])
    }

    @Test func partsWithoutANameAddSetsToThePreviousExercise() {
        let result = parser.parse("bench warmup 40x10, 60x5, 80x8x3 rpe 8, rdl 100x10")
        #expect(result.issues.isEmpty)
        #expect(result.entries.count == 2)
        let bench = result.entries[0].sets
        #expect(bench.count == 5)
        #expect(bench[0] == QuickLogSet(kind: .warmup, reps: 10, weightKg: 40))
        #expect(bench[1] == QuickLogSet(reps: 5, weightKg: 60))
        #expect(bench[4] == QuickLogSet(reps: 8, weightKg: 80, rpe: 8))
    }

    @Test func nameAloneAddsTheExerciseWithoutSets() {
        let result = parser.parse("bench")
        #expect(result.issues.isEmpty)
        #expect(result.entries.count == 1)
        #expect(result.entries[0].exercise?.id == Self.bench)
        #expect(result.entries[0].sets.isEmpty)
    }

    @Test func defaultUnitAppliesOnlyToWeightsWithoutAUnit() {
        let pounds = poundsParser.parse("bench 225x5, 100kg x 5, pullups bw+45 x 5")
        #expect(pounds.issues.isEmpty)
        let weights = pounds.entries.flatMap(\.sets).compactMap(\.weightKg)
        #expect(weights.count == 3)
        #expect(abs(weights[0] - 225 * Self.poundsToKilograms) < 1e-9)
        #expect(weights[1] == 100)
        #expect(abs(weights[2] - 45 * Self.poundsToKilograms) < 1e-9)
    }

    @Test func inexactNamesUseTheBestSearchHitAndSayso() {
        let result = parser.parse("incline dumbbell pres 30x10x3")
        let entry = result.entries[0]
        #expect(entry.exercise != nil)
        #expect(!entry.isExactMatch)
        #expect(entry.rawName == "incline dumbbell pres")
        #expect(entry.sets.count == 3)
    }

    @Test func unknownExercisesKeepTheirSetsAndTypedName() {
        let result = parser.parse("Zorblax Curlz 20x10x2")
        #expect(result.issues.isEmpty)
        #expect(result.entries.count == 1)
        #expect(result.entries[0].exercise == nil)
        #expect(result.entries[0].rawName == "Zorblax Curlz")
        #expect(result.entries[0].sets == Array(repeating: QuickLogSet(reps: 10, weightKg: 20), count: 2))
    }

    @Test(arguments: [
        ("80x8x3", QuickLogIssue.Reason.missingExercise),
        ("bench 80x8x3x2", .unreadableSets),
        ("bench 80x8 potato", .unreadableSets),
        ("bench 80kg 90kg x 5", .unreadableSets),
        ("bench 80 +", .unreadableSets),
        ("bench 80x8 rpe", .unreadableSets),
        ("bench 80x8x3 rpe 8 rpe 9", .unreadableSets),
        ("bench 80x8x3 rpe 11", .outOfRange),
        ("bench 80x8x3 rpe 8.3", .outOfRange),
        ("bench 80x8x50", .outOfRange),
        ("bench 80x2.5", .outOfRange),
        ("bench 5000x5", .outOfRange),
        ("bench 80x0", .outOfRange),
        ("bench 80x8 rir 11", .outOfRange)
    ])
    func reportsWhatItCannotRead(text: String, reason: QuickLogIssue.Reason) {
        let result = parser.parse(text)
        #expect(result.entries.isEmpty)
        #expect(result.issues == [QuickLogIssue(text: text, reason: reason)])
    }

    @Test func oneBadPartDoesNotLoseTheOthers() {
        let result = parser.parse("bench 80x8x3, rdl 100xx, squat 100x5")
        #expect(result.entries.map { $0.exercise?.id } == [Self.bench, "Barbell_Squat"])
        #expect(result.issues.count == 1)
        #expect(result.issues[0].text == "rdl 100xx")
    }

    @Test func emptyInputGivesNothing() {
        #expect(parser.parse("") == QuickLogResult(entries: [], issues: []))
        #expect(parser.parse(" , ;\n ") == QuickLogResult(entries: [], issues: []))
    }

    @Test func parsingIsDeterministic() {
        let text = Self.phrasings.map(\.text).joined(separator: ", ")
        #expect(parser.parse(text) == parser.parse(text))
    }
}
