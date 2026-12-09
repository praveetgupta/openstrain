import Adapters
import CoreModels

/// Shape of `Tests/Fixtures/devices/<profile id>.json`: what a device's data looks like when it
/// arrives through Apple Health. Hand-written from public documentation, never real user data.
struct DeviceFixture: Decodable {
    /// Must equal the file name and `DeviceProfile.id`.
    let profile: String
    /// Where the strings come from: "hand-written" until a device report replaces them.
    let provenance: String
    /// Sources that must match the profile (one device can appear under several source names).
    let sources: [HKSourceInfo]
    /// Sources that must NOT match the profile.
    let nonMatchingSources: [HKSourceInfo]
    /// Data types the device writes. Must be a subset of the profile's `expected`.
    let dataTypes: [DataType]
    let hrvMetric: HRVMetric?
    let recoveryMode: RecoveryMode
}
