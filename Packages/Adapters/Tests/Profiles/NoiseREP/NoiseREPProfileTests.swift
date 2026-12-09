import Adapters
import CoreModels
import Testing

@Suite struct NoiseREPProfileTests {
    @Test func isReadyButNotEnabled() throws {
        try DisabledProfileChecks.check(.noiseRep, flag: .noiseRep)
    }

    @Test func isLowConfidenceAndIgnoresUnverifiedHRV() {
        let profile = DeviceProfile.noiseRep
        #expect(profile.quirks == [.sleepWithoutAwake, .lowConfidence])
        #expect(profile.hrvMetric == nil && profile.hrvDensity == .none)
        #expect(!profile.expected.contains(.hrv))
        #expect(profile.rhrStrategy == .computeFromOvernightHR)
    }

    @Test func appleWatchNoiseAppIsNotMistakenForTheBand() {
        let registry = DisabledProfileChecks.registry(flags: FeatureFlags(enabled: [.noiseRep]))
        let watchNoiseApp = HKSourceInfo(sourceName: "Noise", productType: "Watch7,5", deviceModel: "Watch")
        #expect(registry.match(watchNoiseApp)?.id == "apple_watch")
    }
}
