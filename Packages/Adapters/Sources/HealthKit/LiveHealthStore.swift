#if canImport(HealthKit) && os(iOS)
import CoreModels
import Foundation
import HealthKit

/// `HealthStoreProviding` on top of `HKHealthStore`. The only file that touches HealthKit types;
/// everything it returns is in the app's own units (see `HealthSample`).
///
/// Verified on a device by the device tests, not by unit tests: the Simulator's Health store is
/// empty and cannot grant access without a person.
public struct LiveHealthStore: HealthStoreProviding {
    private let store = HKHealthStore()

    public init() {}

    public func isHealthDataAvailable() -> Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    public func requestAuthorization(read types: Set<DataType>, writeWorkouts: Bool) async throws {
        let read = Set(types.compactMap { Self.sampleType(for: $0) as HKObjectType? })
        let share: Set<HKSampleType> = writeWorkouts ? [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned)] : []
        try await store.requestAuthorization(toShare: share, read: read)
    }

    public func changes(of type: DataType, since anchor: Data?, from: Date?) async throws -> HealthChanges {
        guard let sampleType = Self.sampleType(for: type) else { return HealthChanges(added: [], anchor: anchor) }
        let previous = try anchor.flatMap { try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let predicate = from.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        let result: (samples: [HKSample], deleted: [String], anchor: HKQueryAnchor?) = try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: sampleType,
                predicate: predicate,
                anchor: previous,
                limit: HKObjectQueryNoLimit
            ) { _, samples, deleted, newAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (samples ?? [], (deleted ?? []).map(\.uuid.uuidString), newAnchor))
                }
            }
            store.execute(query)
        }
        let encoded = try result.anchor.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return HealthChanges(added: try await convert(result.samples, as: type), deletedIDs: result.deleted, anchor: encoded)
    }

    public func samples(of type: DataType, from: Date, to: Date) async throws -> [HealthSample] {
        guard let sampleType = Self.sampleType(for: type) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        let found: [HKSample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: sampleType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: sort) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            }
            store.execute(query)
        }
        return try await convert(found, as: type)
    }

    public func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: start)
        if let kilocalories, kilocalories > 0 {
            let energy = HKQuantitySample(
                type: HKQuantityType(.activeEnergyBurned),
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kilocalories),
                start: start,
                end: end
            )
            try await builder.addSamples([energy])
        }
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout() else { throw AdapterError.unavailable }
        return workout.uuid.uuidString
    }

    /// One observer query per type plus hourly background delivery. Not verified: it needs the
    /// background-delivery entitlement, which only a paid team can sign.
    public func observeChanges(of types: Set<DataType>, onChange: @escaping @Sendable () async -> Void) async throws {
        for type in types {
            guard let sampleType = Self.sampleType(for: type) else { continue }
            let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { _, completion, error in
                let done = CompletionBox(completion)
                guard error == nil else {
                    done.call()
                    return
                }
                Task {
                    await onChange()
                    done.call()
                }
            }
            store.execute(query)
            try await store.enableBackgroundDelivery(for: sampleType, frequency: .hourly)
        }
    }

    // MARK: Mapping

    static func sampleType(for type: DataType) -> HKSampleType? {
        switch type {
        case .heartRate: HKQuantityType(.heartRate)
        case .hrv: HKQuantityType(.heartRateVariabilitySDNN)
        case .rrIntervals: HKSeriesType.heartbeat()
        case .restingHR: HKQuantityType(.restingHeartRate)
        case .respiratoryRate: HKQuantityType(.respiratoryRate)
        case .spo2: HKQuantityType(.oxygenSaturation)
        case .wristTemperature: HKQuantityType(.appleSleepingWristTemperature)
        case .vo2max: HKQuantityType(.vo2Max)
        case .steps: HKQuantityType(.stepCount)
        case .activeEnergy: HKQuantityType(.activeEnergyBurned)
        case .sleep: HKCategoryType(.sleepAnalysis)
        case .workouts: HKObjectType.workoutType()
        case .bodyMass: HKQuantityType(.bodyMass)
        case .menstrualFlow: nil
        }
    }

    /// The unit each quantity is read in, and the factor that turns it into the app's unit.
    private static func unit(for type: DataType) -> (unit: HKUnit, factor: Double)? {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        switch type {
        case .heartRate, .restingHR, .respiratoryRate: return (perMinute, 1)
        case .hrv: return (.secondUnit(with: .milli), 1)
        case .spo2: return (.percent(), 100)
        case .wristTemperature: return (.degreeCelsius(), 1)
        case .vo2max: return (HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute())), 1)
        case .steps: return (.count(), 1)
        case .activeEnergy: return (.kilocalorie(), 1)
        case .bodyMass: return (.gramUnit(with: .kilo), 1)
        case .rrIntervals, .sleep, .workouts, .menstrualFlow: return nil
        }
    }

    private func convert(_ samples: [HKSample], as type: DataType) async throws -> [HealthSample] {
        var converted: [HealthSample] = []
        converted.reserveCapacity(samples.count)
        for sample in samples {
            var value = HealthSample(
                id: sample.uuid.uuidString,
                dataType: type,
                start: sample.startDate,
                end: sample.endDate,
                source: Self.sourceInfo(sample),
                timeZoneID: sample.metadata?[HKMetadataKeyTimeZone] as? String
            )
            if let quantity = sample as? HKQuantitySample, let unit = Self.unit(for: type) {
                value.value = quantity.quantity.doubleValue(for: unit.unit) * unit.factor
            } else if let category = sample as? HKCategorySample, type == .sleep {
                value.sleepStage = Self.sleepStage(category.value)
            } else if let workout = sample as? HKWorkout {
                value.workout = Self.details(of: workout)
            } else if let series = sample as? HKHeartbeatSeriesSample {
                value.beats = try await beats(of: series)
            }
            converted.append(value)
        }
        return converted
    }

    private static func sourceInfo(_ sample: HKSample) -> HKSourceInfo {
        HKSourceInfo(
            sourceName: sample.sourceRevision.source.name,
            bundleIdentifier: sample.sourceRevision.source.bundleIdentifier,
            productType: sample.sourceRevision.productType,
            deviceName: sample.device?.name,
            deviceManufacturer: sample.device?.manufacturer,
            deviceModel: sample.device?.model
        )
    }

    private static func sleepStage(_ value: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: .inBed
        case .awake: .awake
        case .asleepCore: .light
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .asleepUnspecified: .asleepUnspecified
        default: nil
        }
    }

    private static func details(of workout: HKWorkout) -> HealthSample.WorkoutDetails {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        let distance = [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
            .compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }
            .max()
        return HealthSample.WorkoutDetails(
            type: workoutType(workout.workoutActivityType),
            kilocalories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            distanceMeters: distance,
            averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: perMinute),
            maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: perMinute)
        )
    }

    private static func workoutType(_ activity: HKWorkoutActivityType) -> WorkoutType {
        switch activity {
        case .traditionalStrengthTraining: .strength
        case .functionalStrengthTraining, .coreTraining, .crossTraining: .functionalStrength
        case .running: .running
        case .walking: .walking
        case .hiking: .hiking
        case .cycling: .cycling
        case .swimming: .swimming
        case .rowing: .rowing
        case .elliptical: .elliptical
        case .highIntensityIntervalTraining: .hiit
        case .yoga, .mindAndBody, .flexibility: .yoga
        case .pilates: .pilates
        case .cardioDance, .socialDance: .dance
        case .stairClimbing, .stairs: .stairClimbing
        case .tennis, .badminton, .squash, .tableTennis, .racquetball, .pickleball: .racketSport
        case .soccer, .basketball, .cricket, .hockey, .volleyball, .rugby, .handball, .baseball, .americanFootball: .teamSport
        default: .other
        }
    }

    /// The beats of one heartbeat series, as offsets from its start.
    private func beats(of series: HKHeartbeatSeriesSample) async throws -> [HealthSample.Beat] {
        try await withCheckedThrowingContinuation { continuation in
            let collected = BeatCollector()
            let query = HKHeartbeatSeriesQuery(heartbeatSeries: series) { _, offset, precededByGap, done, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                collected.append(HealthSample.Beat(offset: offset, precededByGap: precededByGap))
                if done { continuation.resume(returning: collected.beats) }
            }
            store.execute(query)
        }
    }
}

/// Carries HealthKit's completion handler into a task. HealthKit expects exactly one call.
private struct CompletionBox: @unchecked Sendable {
    private let completion: () -> Void

    init(_ completion: @escaping () -> Void) {
        self.completion = completion
    }

    func call() {
        completion()
    }
}

/// Collects beats delivered one at a time by HealthKit's serial callback queue.
private final class BeatCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [HealthSample.Beat] = []

    var beats: [HealthSample.Beat] {
        lock.withLock { stored }
    }

    func append(_ beat: HealthSample.Beat) {
        lock.withLock { stored.append(beat) }
    }
}
#endif
