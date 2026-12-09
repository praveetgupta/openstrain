import Foundation

/// One (data type, source, device) group the probe found in Apple Health.
/// Names and counts only. It never carries health values.
struct ProbeSourceSummary: Identifiable, Equatable, Sendable {
    let dataType: String
    let sourceName: String
    let bundleIdentifier: String
    /// `HKSourceRevision.productType`, e.g. "Watch7,5". Nil when HealthKit has none.
    let productType: String?
    /// Manufacturer, model and name from `HKDevice`, joined with " / ". Nil when the sample has no device.
    let device: String?
    let sampleCount: Int

    var id: String {
        [dataType, sourceName, bundleIdentifier, productType ?? "", device ?? ""].joined(separator: "|")
    }
}

/// Heart-rate numbers shown on screen so the owner can sanity-check them. Not part of the report.
struct ProbeHeartRateSummary: Equatable, Sendable {
    let sampleCount: Int
    let minBPM: Double?
    let maxBPM: Double?
    let meanBPM: Double?
    let latestSample: Date?

    static let empty = ProbeHeartRateSummary(sampleCount: 0, minBPM: nil, maxBPM: nil, meanBPM: nil, latestSample: nil)
}

struct ProbeResult: Equatable, Sendable {
    let windowStart: Date
    let windowEnd: Date
    let heartRate: ProbeHeartRateSummary
    /// Sorted by data type, then by sample count (largest first).
    let sources: [ProbeSourceSummary]
    /// Probed data types that returned no samples. HealthKit hides read permissions, so this can
    /// mean "no data" or "permission not granted".
    let emptyTypes: [String]
    /// Data types whose query failed, with the error text.
    let failedTypes: [String: String]
}

/// What the probe screen needs from HealthKit. The live implementation is `LiveHealthProbe`;
/// tests use a fake.
protocol HealthProbing: Sendable {
    /// `false` when the build has no HealthKit entitlement (`OPENSTRAIN_HEALTHKIT = NO`).
    var isCompiledIn: Bool { get }
    func isHealthDataAvailable() -> Bool
    func requestAuthorization() async throws
    func readLastSevenDays(endingAt now: Date) async throws -> ProbeResult
}

/// Used when the build has no HealthKit entitlement.
struct DisabledHealthProbe: HealthProbing {
    struct NotCompiledIn: Error {}

    var isCompiledIn: Bool { false }
    func isHealthDataAvailable() -> Bool { false }
    func requestAuthorization() async throws { throw NotCompiledIn() }
    func readLastSevenDays(endingAt now: Date) async throws -> ProbeResult { throw NotCompiledIn() }
}

enum HealthProbeFactory {
    static func make() -> any HealthProbing {
        #if HEALTHKIT_ENABLED
        LiveHealthProbe()
        #else
        DisabledHealthProbe()
        #endif
    }
}
