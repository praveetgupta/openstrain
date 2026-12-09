import Foundation
import Observation

@MainActor
@Observable
final class HealthKitProbeModel {
    enum Phase: Equatable {
        case idle
        case unavailable(String)
        case requestingAuthorization
        case reading
        case finished(ProbeResult)
        case failed(String)
    }

    private(set) var phase: Phase = .idle

    private let probe: any HealthProbing
    private let now: @Sendable () -> Date

    init(probe: any HealthProbing, now: @escaping @Sendable () -> Date = { Date() }) {
        self.probe = probe
        self.now = now
    }

    var isBusy: Bool {
        phase == .requestingAuthorization || phase == .reading
    }

    func run() async {
        guard !isBusy else { return }
        guard probe.isCompiledIn else {
            phase = .unavailable(
                "This build has no HealthKit entitlement (OPENSTRAIN_HEALTHKIT = NO). "
                    + "Use manual logging, an Apple Health export or sample data."
            )
            return
        }
        guard probe.isHealthDataAvailable() else {
            phase = .unavailable("Health data is not available on this device.")
            return
        }
        phase = .requestingAuthorization
        do {
            try await probe.requestAuthorization()
            phase = .reading
            phase = .finished(try await probe.readLastSevenDays(endingAt: now()))
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    /// Text for the device report: status, counts and source names. No health values, and
    /// personal device names ("Asha's Apple Watch") are redacted.
    var reportText: String {
        var lines = [
            "OpenStrain HealthKit probe",
            "app version: \(AppBuild.versionDescription)",
            "healthkit compiled in: \(probe.isCompiledIn)",
            "paid dev account flag: \(AppBuild.paidDevAccount)"
        ]
        switch phase {
        case .idle:
            lines.append("status: not run")
        case .unavailable(let reason):
            lines.append("status: unavailable (\(reason))")
        case .requestingAuthorization:
            lines.append("status: requesting authorization")
        case .reading:
            lines.append("status: reading")
        case .failed(let message):
            lines.append("status: FAILED (\(message))")
        case .finished(let result):
            lines.append("status: finished")
            lines.append("heartRate samples (7 days): \(result.heartRate.sampleCount)")
            lines.append("types with no samples: \(result.emptyTypes.isEmpty ? "none" : result.emptyTypes.joined(separator: ", "))")
            for (type, message) in result.failedTypes.sorted(by: { $0.key < $1.key }) {
                lines.append("type FAILED: \(type): \(message)")
            }
            lines.append("dataType | source | bundle id | product type | device | samples")
            for source in result.sources {
                let fields = [
                    source.dataType,
                    Self.redactOwnerName(source.sourceName),
                    source.bundleIdentifier,
                    source.productType ?? "-",
                    source.device.map(Self.redactOwnerName) ?? "-",
                    String(source.sampleCount)
                ]
                lines.append(fields.joined(separator: " | "))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// "Asha's Apple Watch" → "<owner>'s Apple Watch". Works with straight and curly apostrophes.
    nonisolated static func redactOwnerName(_ name: String) -> String {
        for apostrophe in ["’s ", "'s "] {
            if let range = name.range(of: apostrophe) {
                return "<owner>'s " + name[range.upperBound...]
            }
        }
        return name
    }

    /// Error text with domain and code, so a signing or entitlement failure is identifiable.
    nonisolated static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
    }
}
