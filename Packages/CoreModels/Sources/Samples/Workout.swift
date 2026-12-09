import Foundation

public enum WorkoutType: String, CaseIterable, Codable, Hashable, Sendable {
    case strength
    case functionalStrength = "functional_strength"
    case running, walking, hiking, cycling, swimming, rowing, elliptical
    case hiit, yoga, pilates, dance
    case stairClimbing = "stair_climbing"
    case racketSport = "racket_sport"
    case teamSport = "team_sport"
    case other

    /// Strength sessions get muscular load from logged sets (spec §7.7).
    public var isStrength: Bool { self == .strength || self == .functionalStrength }
}

/// A workout from a device, an import or the in-app logger. Scores (`strain`, `trimp`,
/// `muscularLoad`) are filled in by scoring, never by the adapter.
public struct Workout: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var timeZoneID: String
    public var type: WorkoutType
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var kilocalories: Double?
    public var distanceMeters: Double?
    public var notes: String?
    /// The routine this session was started from, if any.
    public var routineID: UUID?
    public var strain: Double?
    public var trimp: Double?
    public var muscularLoad: Double?

    public init(
        id: UUID = UUID(),
        start: Date,
        end: Date,
        timeZoneID: String,
        type: WorkoutType,
        averageHeartRate: Double? = nil,
        maxHeartRate: Double? = nil,
        kilocalories: Double? = nil,
        distanceMeters: Double? = nil,
        notes: String? = nil,
        routineID: UUID? = nil,
        strain: Double? = nil,
        trimp: Double? = nil,
        muscularLoad: Double? = nil
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.timeZoneID = timeZoneID
        self.type = type
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
        self.kilocalories = kilocalories
        self.distanceMeters = distanceMeters
        self.notes = notes
        self.routineID = routineID
        self.strain = strain
        self.trimp = trimp
        self.muscularLoad = muscularLoad
    }

    public var durationSeconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
}
