import CoreModels

extension DeviceProfile {
    /// Apple Watch: everything, with dense SDNN and heartbeat series.
    public static let appleWatch = DeviceProfile(
        id: "apple_watch",
        displayName: "Apple Watch",
        expected: Set(DataType.allCases),
        hrvMetric: .sdnn,
        hrvDensity: .dense,
        rhrStrategy: .useDeviceRHR,
        quirks: [.wristTemperatureOnSomeModels],
        defaultPriority: 1,
        matches: { info in
            (info.productType?.hasPrefix("Watch") ?? false)
                || info.deviceModel == "Watch"
                || ((info.deviceManufacturer?.contains("Apple") ?? false) && info.mentions("Watch"))
        }
    )

    /// WHOOP through its own Apple Health integration. It writes no HRV, so Recovery (Lite).
    public static let whoopHK = DeviceProfile(
        id: "whoop_hk",
        displayName: "WHOOP",
        expected: [.heartRate, .restingHR, .respiratoryRate, .spo2, .sleep, .workouts],
        hrvMetric: nil,
        hrvDensity: .none,
        rhrStrategy: .useDeviceRHR,
        defaultPriority: 0,
        matches: { $0.mentions("whoop") }
    )

    public static let whoopBLE = DeviceProfile(
        id: "whoop_ble",
        displayName: "WHOOP (Bluetooth)",
        expected: [.heartRate, .rrIntervals, .sleep],
        hrvMetric: .rmssd,
        hrvDensity: .dense,
        rhrStrategy: .computeFromOvernightHR,
        defaultPriority: 0,
        matches: { _ in false }
    )

    /// The iPhone itself: steps and energy only. Never a recovery source.
    public static let iPhone = DeviceProfile(
        id: "iphone",
        displayName: "iPhone",
        expected: [.steps, .activeEnergy, .bodyMass, .menstrualFlow],
        hrvMetric: nil,
        hrvDensity: .none,
        rhrStrategy: .computeFromOvernightHR,
        defaultPriority: 2,
        canBePrimaryRecoverySource: false,
        // Every app on an iPhone reports an iPhone product type. Only Apple's own Health source
        // (bundle identifier "com.apple.health…") is the phone itself; MyFitnessPal is not.
        matches: { info in
            let isPhone = (info.productType?.hasPrefix("iPhone") ?? false) || info.deviceModel == "iPhone"
            let isApple = info.bundleIdentifier?.hasPrefix("com.apple.health") ?? true
            return isPhone && isApple
        }
    )

    /// Generated demo data: behaves like a watch with dense SDNN.
    public static let sample = DeviceProfile(
        id: "sample",
        displayName: "Sample data",
        expected: Set(DataType.allCases).subtracting([.rrIntervals, .menstrualFlow]),
        hrvMetric: .sdnn,
        hrvDensity: .dense,
        rhrStrategy: .useDeviceRHR,
        defaultPriority: 0,
        matches: { $0.sourceName == SampleDataSet.origin.sourceName && $0.deviceModel == SampleDataSet.origin.deviceModel }
    )
}

/// The known profiles and the lookup from an Apple Health source to one of them.
public struct DeviceProfileRegistry: Sendable {
    public let profiles: [DeviceProfile]
    public let flags: FeatureFlags

    /// `profiles` are tried in order; the first enabled match wins, so list dedicated wearables
    /// before watches and phones.
    public init(profiles: [DeviceProfile] = DeviceProfileRegistry.builtIn, flags: FeatureFlags = .release) {
        self.profiles = profiles
        self.flags = flags
    }

    /// Profiles that are on in v1.0, plus the ones waiting behind flags.
    public static let builtIn: [DeviceProfile] = [.whoopHK, .whoopBLE] + behindFlags + [.appleWatch, .iPhone, .sample]

    /// The four finished-but-disabled device profiles (lane B's, in their own folders).
    public static let behindFlags: [DeviceProfile] = DeviceProfile.disabledInV1

    /// Profiles whose flag is on (or that have none).
    public var enabledProfiles: [DeviceProfile] {
        profiles.filter { flags.allows($0.featureFlag) }
    }

    public func profile(id: String) -> DeviceProfile? {
        profiles.first { $0.id == id }
    }

    /// The profile for a source, or nil for an unrecognised source (the user can assign one by hand).
    public func match(_ info: HKSourceInfo) -> DeviceProfile? {
        enabledProfiles.first { $0.matches(info) }
    }
}
