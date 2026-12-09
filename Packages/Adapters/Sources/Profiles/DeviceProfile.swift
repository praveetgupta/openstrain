import CoreModels

/// What Apple Health says about where a sample came from (`HKSourceRevision` and `HKDevice`).
/// A plain value, so profiles can be matched and tested without HealthKit.
public struct HKSourceInfo: Codable, Hashable, Sendable {
    public var sourceName: String?
    public var bundleIdentifier: String?
    /// For example "Watch7,5" or "iPhone17,1".
    public var productType: String?
    public var deviceName: String?
    public var deviceManufacturer: String?
    public var deviceModel: String?

    public init(
        sourceName: String? = nil,
        bundleIdentifier: String? = nil,
        productType: String? = nil,
        deviceName: String? = nil,
        deviceManufacturer: String? = nil,
        deviceModel: String? = nil
    ) {
        self.sourceName = sourceName
        self.bundleIdentifier = bundleIdentifier
        self.productType = productType
        self.deviceName = deviceName
        self.deviceManufacturer = deviceManufacturer
        self.deviceModel = deviceModel
    }

    public init(_ origin: RecordOrigin) {
        self.init(
            sourceName: origin.sourceName,
            bundleIdentifier: origin.bundleIdentifier,
            productType: origin.productType,
            deviceName: origin.deviceName,
            deviceManufacturer: origin.deviceManufacturer,
            deviceModel: origin.deviceModel
        )
    }

    /// True when any name-like field contains `text`, ignoring case. The loose matching rule
    /// profiles use until a real device report pins the exact strings down.
    public func mentions(_ text: String) -> Bool {
        [sourceName, bundleIdentifier, deviceName, deviceManufacturer, deviceModel]
            .contains { $0?.range(of: text, options: .caseInsensitive) != nil }
    }
}

/// Switches for devices and connectors that are built but not released. All are off in v1.0.
/// Turning a device on needs a report from a real owner of that device (spec §6.1).
public enum FeatureFlag: String, CaseIterable, Codable, Hashable, Sendable {
    case fitbitAir = "FEATURE_FITBIT_AIR"
    case garminCirqa = "FEATURE_GARMIN_CIRQA"
    case noiseRep = "FEATURE_NOISE_REP"
    case amazfitHelio = "FEATURE_AMAZFIT_HELIO"
    case googleHealthAPI = "FEATURE_GOOGLE_HEALTH_API"
    case garminAPI = "FEATURE_GARMIN_API"
    case zeppAPI = "FEATURE_ZEPP_API"
    case aggregator = "FEATURE_AGGREGATOR"
}

/// The set of flags that are on. The app builds one and passes it down; nothing reads a global.
public struct FeatureFlags: Hashable, Sendable {
    public var enabled: Set<FeatureFlag>

    public init(enabled: Set<FeatureFlag> = []) {
        self.enabled = enabled
    }

    /// v1.0: every flag off.
    public static let release = FeatureFlags()

    /// A nil flag means "always on".
    public func allows(_ flag: FeatureFlag?) -> Bool {
        flag.map(enabled.contains) ?? true
    }
}

public enum HRVDensity: String, Codable, Hashable, Sendable {
    /// Beat-to-beat or many samples per night.
    case dense
    /// One to three samples per night.
    case sparse
    case none
}

public enum RHRStrategy: String, Codable, Hashable, Sendable {
    /// Trust the resting heart rate the device writes.
    case useDeviceRHR
    /// The device writes none (or an unreliable one): lowest 5-minute mean of overnight heart rate.
    case computeFromOvernightHR
}

public enum Quirk: String, Codable, Hashable, Sendable {
    /// Sleep arrives as one asleep block with no awake segments.
    case sleepWithoutAwake
    /// Workout heart rate is only a high and a low value, not a series.
    case workoutHROnlyMinMax
    /// Data reaches Apple Health only when the companion app syncs in the foreground: show "last synced".
    case needsCompanionForegroundSync
    /// Values are few or unverified: scores from this device are low confidence.
    case lowConfidence
    /// Wrist temperature exists only on some models.
    case wristTemperatureOnSomeModels
}

/// What one kind of device provides through Apple Health, and how to recognise it.
public struct DeviceProfile: Identifiable, Sendable {
    /// Stable identifier, stored with sources and exported as `source_profile`.
    public let id: String
    public let displayName: String
    /// Nil means always on.
    public let featureFlag: FeatureFlag?
    /// Data types this device is known to write to Apple Health.
    public let expected: Set<DataType>
    /// Nil when the device shares no HRV through Apple Health: Recovery (Lite).
    public let hrvMetric: HRVMetric?
    public let hrvDensity: HRVDensity
    public let rhrStrategy: RHRStrategy
    public let quirks: [Quirk]
    /// Lower wins when two sources overlap: dedicated wearable 0, watch 1, phone 2.
    public let defaultPriority: Int
    /// False for sources that cannot drive Recovery at all, such as a phone.
    public let canBePrimaryRecoverySource: Bool
    public let matches: @Sendable (HKSourceInfo) -> Bool

    public init(
        id: String,
        displayName: String,
        featureFlag: FeatureFlag? = nil,
        expected: Set<DataType>,
        hrvMetric: HRVMetric?,
        hrvDensity: HRVDensity,
        rhrStrategy: RHRStrategy,
        quirks: [Quirk] = [],
        defaultPriority: Int,
        canBePrimaryRecoverySource: Bool = true,
        matches: @escaping @Sendable (HKSourceInfo) -> Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.featureFlag = featureFlag
        self.expected = expected
        self.hrvMetric = hrvMetric
        self.hrvDensity = hrvDensity
        self.rhrStrategy = rhrStrategy
        self.quirks = quirks
        self.defaultPriority = defaultPriority
        self.canBePrimaryRecoverySource = canBePrimaryRecoverySource
        self.matches = matches
    }

    /// Full Recovery needs dense HRV. Everything else is Recovery (Lite), spec §7.8b.
    public var recoveryMode: RecoveryMode {
        hrvMetric != nil && hrvDensity == .dense ? .full : .lite
    }

    /// Recovery (Lite) with HRV added back at a reduced weight (for example Amazfit Helio).
    public var usesSparseHRV: Bool {
        hrvMetric != nil && hrvDensity == .sparse
    }
}
