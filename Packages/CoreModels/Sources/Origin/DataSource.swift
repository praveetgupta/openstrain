import Foundation

/// Where data entered the app. Raw values are stored in the database: do not rename them.
public enum SourceKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// Apple Health. The device behind it is identified by a device profile (spec §6.1).
    case healthkit
    case manual
    /// Apple Health `export.zip` import.
    case appleExport = "apple_export"
    /// The member's own WHOOP CSV export. Shown as "WHOOP (imported)", never as our score.
    case whoopExport = "whoop_export"
    /// Synthetic demo data.
    case sample
    case bluetoothHeartRate = "bluetooth_hr"
    // Cloud and Android connectors. Interface and mapping only in v1.0, all switched off.
    case healthConnect = "health_connect"
    case googleHealth = "google_health"
    case oura, polar, whoop, garmin, withings, zepp, aggregator
}

/// Where one record came from, as reported by the adapter that read it.
///
/// For Apple Health this is the `HKSourceRevision` and `HKDevice` of the sample. The sync engine
/// matches it to a device profile and to a stored `DataSource`.
public struct RecordOrigin: Codable, Hashable, Sendable {
    public var kind: SourceKind
    /// App or device name shown in Apple Health, e.g. "WHOOP". May contain the owner's name
    /// ("Asha's Apple Watch"): never log it.
    public var sourceName: String?
    public var bundleIdentifier: String?
    /// Hardware identifier of the source, e.g. "Watch7,5".
    public var productType: String?
    public var deviceName: String?
    public var deviceManufacturer: String?
    public var deviceModel: String?

    public init(
        kind: SourceKind,
        sourceName: String? = nil,
        bundleIdentifier: String? = nil,
        productType: String? = nil,
        deviceName: String? = nil,
        deviceManufacturer: String? = nil,
        deviceModel: String? = nil
    ) {
        self.kind = kind
        self.sourceName = sourceName
        self.bundleIdentifier = bundleIdentifier
        self.productType = productType
        self.deviceName = deviceName
        self.deviceManufacturer = deviceManufacturer
        self.deviceModel = deviceModel
    }
}

/// A connected source, stored in the `source` table. One row per distinct origin and profile.
public struct DataSource: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var origin: RecordOrigin
    /// Identifier of the device profile this source was matched to, e.g. "apple_watch", "whoop_hk".
    /// Nil for an unrecognised source.
    public var profileID: String?
    /// Lower number wins when two sources overlap. The user can reorder per data type.
    public var priority: Int
    public var connectedAt: Date

    public init(id: UUID = UUID(), origin: RecordOrigin, profileID: String? = nil, priority: Int, connectedAt: Date) {
        self.id = id
        self.origin = origin
        self.profileID = profileID
        self.priority = priority
        self.connectedAt = connectedAt
    }

    public var kind: SourceKind { origin.kind }
}
