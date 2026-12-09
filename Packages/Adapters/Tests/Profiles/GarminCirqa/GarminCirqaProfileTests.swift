import Adapters
import CoreModels
import Testing

@Suite struct GarminCirqaProfileTests {
    @Test func isReadyButNotEnabled() throws {
        try DisabledProfileChecks.check(.garminCirqa, flag: .garminCirqa)
    }

    @Test func computesRestingHeartRateAndFlagsItsSyncQuirks() {
        let profile = DeviceProfile.garminCirqa
        #expect(profile.rhrStrategy == .computeFromOvernightHR)
        #expect(!profile.expected.contains(.restingHR))
        #expect(profile.quirks == [.workoutHROnlyMinMax, .needsCompanionForegroundSync])
        #expect(profile.hrvMetric == nil && !profile.usesSparseHRV)
    }
}
