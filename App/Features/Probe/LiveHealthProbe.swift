#if HEALTHKIT_ENABLED
import CoreModels
import Foundation
import HealthKit
import os

/// Reads the last 7 days from Apple Health and summarises what is there, per source.
///
/// This is the Milestone 0 probe: it answers "does HealthKit sign and return data on this team
/// and device?" and records the real source names and bundle identifiers that the device
/// profiles (spec §6.1) will match on.
struct LiveHealthProbe: HealthProbing {
    private let store = HKHealthStore()
    private let log = AppIdentity.logger("probe")

    private static var probedTypes: [(label: String, type: HKSampleType)] {
        [
            ("heartRate", HKQuantityType(.heartRate)),
            ("hrvSDNN", HKQuantityType(.heartRateVariabilitySDNN)),
            ("heartbeatSeries", HKSeriesType.heartbeat()),
            ("restingHeartRate", HKQuantityType(.restingHeartRate)),
            ("respiratoryRate", HKQuantityType(.respiratoryRate)),
            ("oxygenSaturation", HKQuantityType(.oxygenSaturation)),
            ("sleepingWristTemperature", HKQuantityType(.appleSleepingWristTemperature)),
            ("vo2Max", HKQuantityType(.vo2Max)),
            ("stepCount", HKQuantityType(.stepCount)),
            ("activeEnergy", HKQuantityType(.activeEnergyBurned)),
            ("sleepAnalysis", HKCategoryType(.sleepAnalysis)),
            ("workouts", HKObjectType.workoutType()),
            ("bodyMass", HKQuantityType(.bodyMass))
        ]
    }

    var isCompiledIn: Bool { true }

    func isHealthDataAvailable() -> Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func requestAuthorization() async throws {
        let readTypes = Set(Self.probedTypes.map { $0.type as HKObjectType })
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    func readLastSevenDays(endingAt now: Date) async throws -> ProbeResult {
        let start = now.addingTimeInterval(-7 * 24 * 3600)
        var groups: [ProbeSourceSummary] = []
        var emptyTypes: [String] = []
        var failedTypes: [String: String] = [:]
        var heartRate = ProbeHeartRateSummary.empty

        for (label, type) in Self.probedTypes {
            do {
                let samples = try await samples(of: type, from: start, to: now)
                if samples.isEmpty {
                    emptyTypes.append(label)
                } else {
                    groups.append(contentsOf: Self.group(samples, label: label))
                }
                if label == "heartRate" {
                    heartRate = Self.summariseHeartRate(samples)
                }
                log.info("probe \(label, privacy: .public): \(samples.count, privacy: .public) samples")
            } catch {
                failedTypes[label] = HealthKitProbeModel.describe(error)
                log.error("probe \(label, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }

        let sorted = groups.sorted {
            ($0.dataType, -$0.sampleCount, $0.sourceName) < ($1.dataType, -$1.sampleCount, $1.sourceName)
        }
        return ProbeResult(
            windowStart: start,
            windowEnd: now,
            heartRate: heartRate,
            sources: sorted,
            emptyTypes: emptyTypes,
            failedTypes: failedTypes
        )
    }

    private func samples(of type: HKSampleType, from start: Date, to end: Date) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            }
            store.execute(query)
        }
    }

    private static func group(_ samples: [HKSample], label: String) -> [ProbeSourceSummary] {
        struct Key: Hashable {
            let sourceName: String
            let bundleIdentifier: String
            let productType: String?
            let device: String?
        }
        var counts: [Key: Int] = [:]
        for sample in samples {
            let revision = sample.sourceRevision
            let deviceParts = [sample.device?.manufacturer, sample.device?.model, sample.device?.name].compactMap { $0 }
            let key = Key(
                sourceName: revision.source.name,
                bundleIdentifier: revision.source.bundleIdentifier,
                productType: revision.productType,
                device: deviceParts.isEmpty ? nil : deviceParts.joined(separator: " / ")
            )
            counts[key, default: 0] += 1
        }
        return counts.map { key, count in
            ProbeSourceSummary(
                dataType: label,
                sourceName: key.sourceName,
                bundleIdentifier: key.bundleIdentifier,
                productType: key.productType,
                device: key.device,
                sampleCount: count
            )
        }
    }

    private static func summariseHeartRate(_ samples: [HKSample]) -> ProbeHeartRateSummary {
        let unit = HKUnit.count().unitDivided(by: .minute())
        let quantitySamples = samples.compactMap { $0 as? HKQuantitySample }
        let values = quantitySamples.map { $0.quantity.doubleValue(for: unit) }
        guard !values.isEmpty else { return .empty }
        return ProbeHeartRateSummary(
            sampleCount: values.count,
            minBPM: values.min(),
            maxBPM: values.max(),
            meanBPM: values.reduce(0, +) / Double(values.count),
            latestSample: quantitySamples.map(\.endDate).max()
        )
    }
}
#endif
