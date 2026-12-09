import CoreModels
import Foundation
import Testing
@testable import OpenStrain

@Suite struct ProfileDraftTests {
    private func profile(_ change: (inout ProfileDraft) -> Void) -> Result<UserProfile, ProfileDraft.Issue> {
        var draft = ProfileDraft()
        change(&draft)
        return draft.profile(currentYear: 2026)
    }

    @Test func anEmptyFormIsAValidProfileWithNothingGiven() {
        #expect(profile { _ in } == .success(UserProfile()))
    }

    @Test func metricValuesAreStoredAsTyped() {
        let result = profile { draft in
            draft.sex = .female
            draft.birthYear = "1994"
            draft.height = "168"
            draft.weight = "61,5"
            draft.maxHeartRate = "188"
            draft.restingHeartRate = " 52 "
            draft.sleepNeedHours = "8.25"
        }
        let expected = UserProfile(
            sexForFormulas: .female,
            birthYear: 1994,
            heightCm: 168,
            weightKg: 61.5,
            maxHeartRateOverride: 188,
            restingHeartRateOverride: 52,
            sleepBaselineOverrideSeconds: 8.25 * 3600
        )
        #expect(result == .success(expected))
    }

    @Test func imperialValuesAreConvertedToMetricForStorage() throws {
        let result = profile { draft in
            draft.units = .imperial
            draft.height = "70"
            draft.weight = "165"
        }
        let stored = try result.get()
        #expect(stored.units == .imperial)
        #expect(abs((stored.heightCm ?? 0) - 177.8) < 1e-9)
        #expect(abs((stored.weightKg ?? 0) - 74.842_741) < 1e-5)
    }

    @Test func switchingUnitsConvertsWhatIsTypedAndBack() {
        var draft = ProfileDraft(UserProfile(heightCm: 180, weightKg: 80))
        #expect(draft.height == "180")
        #expect(draft.weight == "80")
        draft.switchUnits(to: .imperial)
        #expect(draft.height == "70.9")
        #expect(draft.weight == "176.4")
        #expect(draft.heightUnit == "in")
        draft.switchUnits(to: .metric)
        #expect(draft.height == "180")
        #expect(draft.weight == "80")
        #expect(draft.weightUnit == "kg")
    }

    @Test(arguments: [
        ("birthYear", "2020", ProfileDraft.Issue.birthYear), ("birthYear", "1890", .birthYear), ("birthYear", "ninety", .birthYear),
        ("height", "30", .height), ("height", "abc", .height), ("weight", "500", .weight), ("weight", "-70", .weight),
        ("maxHeartRate", "260", .maxHeartRate), ("restingHeartRate", "20", .restingHeartRate), ("sleepNeedHours", "14", .sleepNeed)
    ])
    func valuesThatCannotBeRightAreRejectedByField(field: String, value: String, issue: ProfileDraft.Issue) {
        let result = profile { draft in
            switch field {
            case "birthYear": draft.birthYear = value
            case "height": draft.height = value
            case "weight": draft.weight = value
            case "maxHeartRate": draft.maxHeartRate = value
            case "restingHeartRate": draft.restingHeartRate = value
            default: draft.sleepNeedHours = value
            }
        }
        #expect(result == .failure(issue))
        #expect(!issue.message.isEmpty)
    }

    @Test func theHighestRestingValueIsStillBelowTheLowestMaximum() {
        let result = profile { draft in
            draft.maxHeartRate = "120"
            draft.restingHeartRate = "110"
        }
        #expect(result == .success(UserProfile(maxHeartRateOverride: 120, restingHeartRateOverride: 110)))
        #expect(profile { $0.restingHeartRate = "111" } == .failure(.restingHeartRate))
        #expect(profile { $0.maxHeartRate = "119" } == .failure(.maxHeartRate))
    }

    @Test func aStoredProfileRoundTripsThroughTheForm() throws {
        let stored = UserProfile(
            sexForFormulas: .male,
            birthYear: 1990,
            heightCm: 182,
            weightKg: 78.5,
            maxHeartRateOverride: 190,
            restingHeartRateOverride: 50,
            sleepBaselineOverrideSeconds: 7.5 * 3600
        )
        #expect(try ProfileDraft(stored).profile(currentYear: 2026).get() == stored)
        #expect(ProfileDraft(stored).sleepNeedHours == "7.5")
    }
}

@Suite struct OnboardingStateTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func onboardingShowsOnAFirstLaunchAndNotAfterItIsFinished() async {
        let services = AppServices.inMemory()
        #expect(await services.needsOnboarding(arguments: ["app"]))
        await services.finishOnboarding()
        #expect(await services.needsOnboarding(arguments: ["app"]) == false)
    }

    @Test func testRunsSkipItUnlessTheyAskForIt() async {
        let services = AppServices.inMemory()
        #expect(await services.needsOnboarding(arguments: ["app", AppServices.inMemoryArgument]) == false)
        #expect(await services.needsOnboarding(arguments: ["app", AppServices.sampleDataArgument]) == false)
        #expect(await services.needsOnboarding(arguments: ["app", AppServices.inMemoryArgument, AppServices.onboardingArgument]))
    }

    @Test func anInstallThatAlreadyHasDataIsNotOnboardedAgain() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 3, now: now, timeZone: .gmt)
        #expect(await services.needsOnboarding(arguments: ["app"]) == false)
    }

    @Test func deletingAllDataBringsOnboardingBack() async throws {
        let services = AppServices.inMemory()
        await services.finishOnboarding()
        try await services.deleteAllData()
        #expect(await services.needsOnboarding(arguments: ["app"]))
    }

    @Test func savingTheProfileRecalculatesScoresThatDependOnIt() async throws {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 20, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        let before = try #require(try await services.daily.latestSummary()?.metrics.dayStrain)

        // A much lower maximum heart rate makes the same heart rate count as harder work.
        try await services.saveProfile(UserProfile(maxHeartRateOverride: 150), now: now)
        let after = try #require(try await services.daily.latestSummary()?.metrics.dayStrain)
        #expect(after > before)
        #expect(try await services.profile.profile()?.maxHeartRateOverride == 150)
    }
}
