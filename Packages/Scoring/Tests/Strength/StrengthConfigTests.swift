import CoreModels
import Foundation
import Scoring
import Testing

@Suite struct StrengthConfigTests {
    @Test func bundledConfigHasTheSpecDefaults() throws {
        let config = try StrengthConfig.bundled()
        #expect(config.effort.anchors.map(\.rpe) == [6, 8, 10])
        #expect(config.effort.anchors.map(\.factor) == [0.7, 0.85, 1.0])
        #expect(config.effort.missingRPEFactor == 0.85)
        #expect(config.muscularLoad.warmupFactor == 0.3)
        #expect(config.muscularLoad.referenceTRIMP == 60)
        #expect(config.muscularLoad.lambda == 1.0)
        #expect(config.muscularLoad.medianWindowDays == 28)
        #expect(config.muscularLoad.estimatedLoadPerMinuteOfHRReserve == 0.6)
        #expect(config.stimulus.primaryFactor == 1.0)
        #expect(config.stimulus.secondaryFactor == 0.5)
        #expect(config.freshness.tauHoursSmall == 36)
        #expect(config.freshness.tauHoursLarge == 60)
        #expect(config.freshness.lowRecoveryBelow == 34)
        #expect(config.freshness.lowRecoveryTauFactor == 1.2)
        #expect(config.progression.e1rmFormula == .epley)
        #expect(config.progression.e1rmMaxReps == 12)
        #expect(config.progression.brzyckiMaxReps == 10)
        #expect(config.progression.incrementCompoundUpperKg == 2.5)
        #expect(config.progression.incrementCompoundLowerKg == 5)
        #expect((1.0...2.0).contains(config.progression.incrementIsolationKg))
        #expect(config.progression.topOfRangeMaxRPE == 8)
        #expect(config.progression.missedSessionsBeforeDeload == 2)
        #expect(config.progression.deloadFraction == 0.1)
        #expect(config.progression.holdWhenRecoveryBelow == 34)
    }

    @Test func largeMusclesAreTheSpecListPlusTheHipMuscles() throws {
        let large = Set(try StrengthConfig.bundled().freshness.largeMuscles)
        #expect(large.isSuperset(of: [.quads, .hamstrings, .glutes, .upperBack, .lats, .lowerBack, .chest]))
        #expect(large.isDisjoint(with: [.biceps, .triceps, .frontDelts, .sideDelts, .rearDelts, .calves, .forearms, .abs]))
    }

    @Test func decodeNeedsAStrengthObject() {
        #expect(throws: (any Error).self) {
            try StrengthConfig.decode(fromScoringConfig: Data(#"{"algoVersion":"0.1.0"}"#.utf8))
        }
    }

    @Test func validateRejectsValuesOutsideTheirRange() throws {
        let valid = try StrengthConfig.bundled()
        let edits: [(String, (inout StrengthConfig) -> Void)] = [
            ("effort.anchors", { $0.effort.anchors = [$0.effort.anchors[0]] }),
            ("effort.anchors", { $0.effort.anchors[1].rpe = 5 }),
            ("effort.anchors", { $0.effort.anchors[2].factor = 0.5 }),
            ("effort.missingRPEFactor", { $0.effort.missingRPEFactor = 1.2 }),
            ("muscularLoad.warmupFactor", { $0.muscularLoad.warmupFactor = -0.1 }),
            ("muscularLoad.referenceTRIMP", { $0.muscularLoad.referenceTRIMP = 500 }),
            ("muscularLoad.lambda", { $0.muscularLoad.lambda = 3 }),
            ("muscularLoad.medianWindowDays", { $0.muscularLoad.medianWindowDays = 1 }),
            ("muscularLoad.minSessionsForMedian", { $0.muscularLoad.minSessionsForMedian = 0 }),
            ("muscularLoad.minNormalisedLoad", { $0.muscularLoad.minNormalisedLoad = 1.5 }),
            ("muscularLoad.maxNormalisedLoad", { $0.muscularLoad.maxNormalisedLoad = 0.5 }),
            ("muscularLoad.defaultBodyweightKg", { $0.muscularLoad.defaultBodyweightKg = 5 }),
            ("stimulus.primaryFactor", { $0.stimulus.primaryFactor = 2 }),
            ("stimulus.secondaryFactor", { $0.stimulus.secondaryFactor = 1.0; $0.stimulus.primaryFactor = 0.8 }),
            ("freshness.tauHoursSmall", { $0.freshness.tauHoursSmall = 100 }),
            ("freshness.tauHoursLarge", { $0.freshness.tauHoursLarge = 500 }),
            ("freshness.lowRecoveryTauFactor", { $0.freshness.lowRecoveryTauFactor = 0.9 }),
            ("freshness.saturationSets", { $0.freshness.saturationSets = 0 }),
            ("freshness.recoveringFrom", { $0.freshness.recoveringFrom = 0.7 }),
            ("freshness.fatiguedFrom", { $0.freshness.fatiguedFrom = 1.1 }),
            ("progression.e1rmMaxReps", { $0.progression.e1rmMaxReps = 40 }),
            ("progression.brzyckiMaxReps", { $0.progression.brzyckiMaxReps = 15 }),
            ("progression.increments", { $0.progression.incrementIsolationKg = 0 }),
            ("progression.topOfRangeMaxRPE", { $0.progression.topOfRangeMaxRPE = 4 }),
            ("progression.missedSessionsBeforeDeload", { $0.progression.missedSessionsBeforeDeload = 1 }),
            ("progression.deloadFraction", { $0.progression.deloadFraction = 0.5 }),
            ("progression.holdWhenRecoveryBelow", { $0.progression.holdWhenRecoveryBelow = 120 })
        ]
        for (name, edit) in edits {
            var config = valid
            edit(&config)
            #expect(throws: StrengthConfig.ConfigError.outOfRange(name), "\(name)") { try config.validate() }
        }
    }
}
