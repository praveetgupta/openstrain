import CoreModels
import Foundation

/// One Apple Health sample in plain values, already in the app's units.
///
/// `value` units per data type: heartRate and restingHR bpm, hrv ms (SDNN), respiratoryRate
/// breaths/min, spo2 percent 0–100, wristTemperature °C, vo2max mL/kg/min, steps count,
/// activeEnergy kcal, bodyMass kg. Sleep carries `sleepStage`, workouts `workout`, heartbeat
/// series `beats`.
public struct HealthSample: Hashable, Sendable {
    public struct Beat: Hashable, Sendable {
        /// Seconds since the start of the series.
        public var offset: Double
        /// True when beats were missed before this one: the interval to the previous beat is not usable.
        public var precededByGap: Bool

        public init(offset: Double, precededByGap: Bool) {
            self.offset = offset
            self.precededByGap = precededByGap
        }
    }

    public struct WorkoutDetails: Hashable, Sendable {
        public var type: WorkoutType
        public var kilocalories: Double?
        public var distanceMeters: Double?
        public var averageHeartRate: Double?
        public var maxHeartRate: Double?

        public init(
            type: WorkoutType,
            kilocalories: Double? = nil,
            distanceMeters: Double? = nil,
            averageHeartRate: Double? = nil,
            maxHeartRate: Double? = nil
        ) {
            self.type = type
            self.kilocalories = kilocalories
            self.distanceMeters = distanceMeters
            self.averageHeartRate = averageHeartRate
            self.maxHeartRate = maxHeartRate
        }
    }

    /// The Health sample's UUID string.
    public var id: String
    public var dataType: DataType
    public var start: Date
    public var end: Date
    public var source: HKSourceInfo
    /// Time zone recorded with the sample, if any.
    public var timeZoneID: String?
    public var value: Double?
    public var sleepStage: SleepStage?
    public var workout: WorkoutDetails?
    public var beats: [Beat]?

    public init(
        id: String,
        dataType: DataType,
        start: Date,
        end: Date,
        source: HKSourceInfo,
        timeZoneID: String? = nil,
        value: Double? = nil,
        sleepStage: SleepStage? = nil,
        workout: WorkoutDetails? = nil,
        beats: [Beat]? = nil
    ) {
        self.id = id
        self.dataType = dataType
        self.start = start
        self.end = end
        self.source = source
        self.timeZoneID = timeZoneID
        self.value = value
        self.sleepStage = sleepStage
        self.workout = workout
        self.beats = beats
    }
}

/// What changed in Apple Health for one data type since an anchor.
public struct HealthChanges: Hashable, Sendable {
    public var added: [HealthSample]
    /// UUID strings of samples deleted from Apple Health.
    public var deletedIDs: [String]
    /// Encoded anchor to pass to the next call. Nil when the store has none.
    public var anchor: Data?

    public init(added: [HealthSample], deletedIDs: [String] = [], anchor: Data?) {
        self.added = added
        self.deletedIDs = deletedIDs
        self.anchor = anchor
    }
}

/// The slice of HealthKit the adapter uses. The live implementation wraps `HKHealthStore`; tests
/// use a fake, so the adapter and the sync engine are tested without HealthKit.
public protocol HealthStoreProviding: Sendable {
    func isHealthDataAvailable() -> Bool
    /// Asks for read access to `types` and, when `writeWorkouts` is set, to save workouts and their energy.
    func requestAuthorization(read types: Set<DataType>, writeWorkouts: Bool) async throws
    /// Anchored query: everything added or deleted since `anchor` (everything on record when nil),
    /// limited to samples that start at or after `from` when given.
    func changes(of type: DataType, since anchor: Data?, from: Date?) async throws -> HealthChanges
    /// Samples that overlap `from..<to`, oldest first.
    func samples(of type: DataType, from: Date, to: Date) async throws -> [HealthSample]
    /// Saves a strength workout with its active energy. Returns the UUID string of the saved workout.
    func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String
    /// Asks Apple Health to wake the app when new samples of these types arrive (background
    /// delivery; needs the paid entitlement) and calls `onChange` each time. Health is told the
    /// change was handled only after `onChange` returns.
    func observeChanges(of types: Set<DataType>, onChange: @escaping @Sendable () async -> Void) async throws
}

extension HealthStoreProviding {
    /// Stores that cannot deliver in the background do nothing.
    public func observeChanges(of types: Set<DataType>, onChange: @escaping @Sendable () async -> Void) async throws {}
}
