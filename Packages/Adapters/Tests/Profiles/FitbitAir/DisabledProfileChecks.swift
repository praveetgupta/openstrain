import Adapters
import CoreModels
import Testing

/// Checks every finished-but-disabled profile must pass (spec §6.1 "ready but not enabled").
/// Shared by the four device test files.
enum DisabledProfileChecks {
    /// A registry with the four profiles in their place: after WHOOP, before watch and phone.
    static func registry(flags: FeatureFlags) -> DeviceProfileRegistry {
        DeviceProfileRegistry(
            profiles: [.whoopHK] + DeviceProfile.disabledInV1 + [.appleWatch, .iPhone, .sample], flags: flags
        )
    }

    static func check(_ profile: DeviceProfile, flag: FeatureFlag) throws {
        let fixture = try Fixtures.decode(DeviceFixture.self, from: "devices/\(profile.id).json")
        #expect(fixture.profile == profile.id)
        #expect(profile.featureFlag == flag)
        #expect(!fixture.sources.isEmpty)

        let off = registry(flags: .release)
        let on = registry(flags: FeatureFlags(enabled: [flag]))
        let allOn = registry(flags: FeatureFlags(enabled: Set(FeatureFlag.allCases)))
        for source in fixture.sources {
            #expect(off.match(source) == nil, "\(profile.id) must not match while its flag is off: \(source)")
            #expect(on.match(source)?.id == profile.id, "\(source) should match \(profile.id)")
            #expect(allOn.match(source)?.id == profile.id, "\(source) is claimed by another profile")
        }
        for source in fixture.nonMatchingSources {
            #expect(on.match(source)?.id != profile.id, "\(source) should not match \(profile.id)")
        }
        #expect(Set(fixture.dataTypes) == profile.expected)
        #expect(profile.hrvMetric == fixture.hrvMetric)
        #expect(profile.recoveryMode == fixture.recoveryMode)
        #expect(profile.recoveryMode == .lite, "none of the four shares dense HRV")
        #expect(profile.defaultPriority == DeviceProfile.whoopHK.defaultPriority)
        #expect(profile.canBePrimaryRecoverySource)
    }
}

@Suite struct FitbitAirProfileTests {
    @Test func isReadyButNotEnabled() throws {
        try DisabledProfileChecks.check(.fitbitAir, flag: .fitbitAir)
    }

    @Test func sharesNoHRVAndTrustsTheDeviceRestingHeartRate() {
        let profile = DeviceProfile.fitbitAir
        #expect(profile.hrvMetric == nil && profile.hrvDensity == .none && !profile.usesSparseHRV)
        #expect(profile.rhrStrategy == .useDeviceRHR)
        #expect(!profile.expected.contains(.wristTemperature))
        #expect(profile.quirks.isEmpty)
    }

    @Test func theFourProfilesHaveUniqueIdentifiersAndFlags() {
        let profiles = DeviceProfile.disabledInV1
        #expect(profiles.map(\.id) == ["fitbit_air", "garmin_cirqa", "noise_rep", "amazfit_helio"])
        #expect(Set(profiles.compactMap(\.featureFlag)).count == 4)
        let builtIn = Set(DeviceProfileRegistry.builtIn.map(\.id)).subtracting(profiles.map(\.id))
        #expect(builtIn.isDisjoint(with: profiles.map(\.id)))
    }
}
