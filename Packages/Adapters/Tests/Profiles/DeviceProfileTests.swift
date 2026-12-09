import Adapters
import CoreModels
import Foundation
import Testing

@Suite struct DeviceProfileTests {
    private let registry = DeviceProfileRegistry()

    @Test(arguments: ["apple_watch", "whoop_hk"])
    func fixtureMatchesItsProfile(id: String) throws {
        let fixture = try Fixtures.decode(DeviceFixture.self, from: "devices/\(id).json")
        let profile = try #require(registry.profile(id: id))
        #expect(fixture.profile == id)
        for source in fixture.sources {
            #expect(registry.match(source)?.id == id, "\(source) should match \(id)")
        }
        for source in fixture.nonMatchingSources {
            #expect(registry.match(source)?.id != id, "\(source) should not match \(id)")
        }
        #expect(Set(fixture.dataTypes).isSubset(of: profile.expected))
        #expect(profile.hrvMetric == fixture.hrvMetric)
        #expect(profile.recoveryMode == fixture.recoveryMode)
    }

    @Test func profileIdentifiersAreUniqueAndStable() {
        let ids = DeviceProfileRegistry.builtIn.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.contains("apple_watch"))
        #expect(ids.contains("whoop_hk"))
    }

    @Test func dedicatedWearableWinsOverWatchAndPhoneByDefault() {
        #expect(DeviceProfile.whoopHK.defaultPriority < DeviceProfile.appleWatch.defaultPriority)
        #expect(DeviceProfile.appleWatch.defaultPriority < DeviceProfile.iPhone.defaultPriority)
        #expect(!DeviceProfile.iPhone.canBePrimaryRecoverySource)
    }

    @Test func unknownSourceHasNoProfile() {
        #expect(registry.match(HKSourceInfo(sourceName: "Some Scale App", bundleIdentifier: "com.example.scale")) == nil)
        #expect(registry.match(HKSourceInfo()) == nil)
    }

    @Test func onlyApplesOwnHealthSourceOnAPhoneIsTheIPhone() {
        // Seen on a real phone: every app there reports an iPhone product type.
        let health = HKSourceInfo(sourceName: "Asha's iPhone", bundleIdentifier: "com.apple.health.EXAMPLE", productType: "iPhone18,1")
        let foodApp = HKSourceInfo(sourceName: "Some Food App", bundleIdentifier: "com.example.food", productType: "iPhone18,1")
        let band = HKSourceInfo(sourceName: "WHOOP", bundleIdentifier: "com.whoop.iphone", productType: "iPhone18,1")
        #expect(registry.match(health)?.id == "iphone")
        #expect(registry.match(foodApp) == nil)
        #expect(registry.match(band)?.id == "whoop_hk")
        #expect(registry.match(HKSourceInfo(productType: "iPhone18,1"))?.id == "iphone")
    }

    @Test func sampleDataMatchesTheSampleProfile() {
        let profile = registry.match(HKSourceInfo(SampleDataSet.origin))
        #expect(profile?.id == "sample")
        #expect(profile?.recoveryMode == .full)
    }

    @Test func aProfileBehindAFlagMatchesOnlyWhenTheFlagIsOn() {
        let helio = DeviceProfile(
            id: "test_helio",
            displayName: "Test",
            featureFlag: .amazfitHelio,
            expected: [.heartRate, .hrv, .sleep],
            hrvMetric: .sdnn,
            hrvDensity: .sparse,
            rhrStrategy: .useDeviceRHR,
            defaultPriority: 0,
            matches: { $0.mentions("zepp") }
        )
        let source = HKSourceInfo(sourceName: "Zepp")
        let off = DeviceProfileRegistry(profiles: [helio] + DeviceProfileRegistry.builtIn)
        #expect(off.match(source) == nil)
        #expect(off.profile(id: "test_helio") != nil)
        let on = DeviceProfileRegistry(profiles: [helio] + DeviceProfileRegistry.builtIn, flags: FeatureFlags(enabled: [.amazfitHelio]))
        #expect(on.match(source)?.id == "test_helio")
        #expect(helio.recoveryMode == .lite)
        #expect(helio.usesSparseHRV)
    }

    @Test func everyFlagIsOffInTheReleaseConfiguration() {
        #expect(FeatureFlag.allCases.allSatisfy { !FeatureFlags.release.allows($0) })
        #expect(FeatureFlags.release.allows(nil))
        #expect(FeatureFlag.fitbitAir.rawValue == "FEATURE_FITBIT_AIR")
    }

    @Test func matchingIgnoresCase() {
        #expect(HKSourceInfo(deviceManufacturer: "WHOOP").mentions("whoop"))
        #expect(!HKSourceInfo(sourceName: "Health").mentions("whoop"))
    }
}
