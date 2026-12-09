import Foundation
import Testing
@testable import OpenStrain

private struct FakeProbe: HealthProbing {
    struct Failure: Error {}

    var isCompiledIn = true
    var available = true
    var authorizationFails = false
    var result = ProbeResult(
        windowStart: Date(timeIntervalSince1970: 0),
        windowEnd: Date(timeIntervalSince1970: 7 * 86_400),
        heartRate: ProbeHeartRateSummary(sampleCount: 3, minBPM: 48, maxBPM: 151, meanBPM: 72, latestSample: nil),
        sources: [
            ProbeSourceSummary(
                dataType: "heartRate",
                sourceName: "Asha’s Apple Watch",
                bundleIdentifier: "com.example.watch",
                productType: "Watch7,5",
                device: "Apple Inc. / Watch / Asha's Apple Watch",
                sampleCount: 3
            )
        ],
        emptyTypes: ["hrvSDNN"],
        failedTypes: [:]
    )

    func isHealthDataAvailable() -> Bool { available }

    func requestAuthorization() async throws {
        if authorizationFails { throw Failure() }
    }

    func readLastSevenDays(endingAt now: Date) async throws -> ProbeResult { result }
}

@MainActor
@Suite struct HealthKitProbeModelTests {
    @Test func startsIdle() {
        let model = HealthKitProbeModel(probe: FakeProbe())
        #expect(model.phase == .idle)
        #expect(!model.isBusy)
    }

    @Test func successfulRunFinishesWithTheProbeResult() async {
        let probe = FakeProbe()
        let model = HealthKitProbeModel(probe: probe)
        await model.run()
        #expect(model.phase == .finished(probe.result))
    }

    @Test func buildWithoutHealthKitReportsUnavailableInsteadOfFailing() async {
        let model = HealthKitProbeModel(probe: DisabledHealthProbe())
        await model.run()
        guard case .unavailable(let reason) = model.phase else {
            Issue.record("expected .unavailable, got \(model.phase)")
            return
        }
        #expect(reason.contains("OPENSTRAIN_HEALTHKIT"))
    }

    @Test func deviceWithoutHealthDataReportsUnavailable() async {
        let model = HealthKitProbeModel(probe: FakeProbe(available: false))
        await model.run()
        #expect(model.phase == .unavailable("Health data is not available on this device."))
    }

    @Test func authorizationErrorIsShownWithDomainAndCode() async {
        let model = HealthKitProbeModel(probe: FakeProbe(authorizationFails: true))
        await model.run()
        guard case .failed(let message) = model.phase else {
            Issue.record("expected .failed, got \(model.phase)")
            return
        }
        #expect(message.contains("Failure"))
    }

    @Test func reportListsSourcesAndCountsButNoHealthValuesOrOwnerNames() async {
        let model = HealthKitProbeModel(probe: FakeProbe())
        await model.run()
        let report = model.reportText
        #expect(report.contains("status: finished"))
        #expect(report.contains("heartRate | <owner>'s Apple Watch | com.example.watch | Watch7,5"))
        #expect(report.contains("types with no samples: hrvSDNN"))
        #expect(!report.contains("Asha"))
        #expect(!report.contains("151"))
        #expect(!report.contains("48"))
    }

    @Test(arguments: [
        ("Asha’s Apple Watch", "<owner>'s Apple Watch"),
        ("Asha's iPhone", "<owner>'s iPhone"),
        ("WHOOP", "WHOOP"),
        ("Health", "Health")
    ])
    func ownerNamesAreRedacted(input: String, expected: String) {
        #expect(HealthKitProbeModel.redactOwnerName(input) == expected)
    }
}
