import Adapters
import CoreModels
import Testing

@Suite struct HelioStrapProfileTests {
    @Test func isReadyButNotEnabled() throws {
        try DisabledProfileChecks.check(.amazfitHelio, flag: .amazfitHelio)
    }

    @Test func usesSparseSDNNOnTopOfRecoveryLite() {
        let profile = DeviceProfile.amazfitHelio
        #expect(profile.hrvMetric == .sdnn)
        #expect(profile.hrvDensity == .sparse)
        #expect(profile.usesSparseHRV)
        #expect(profile.recoveryMode == .lite)
        #expect(profile.rhrStrategy == .useDeviceRHR)
    }
}
