import CoreModels
import Foundation

/// A strength workout recorded on the watch, as it travels to the iPhone over WatchConnectivity.
///
/// It lives in this package because both the watch app and the iPhone app link it, so the two
/// sides cannot drift apart. The iPhone scores the workout; the watch only records it.
public struct WatchWorkoutPayload: Codable, Equatable, Sendable {
    /// Bump when the shape changes. The iPhone ignores versions it does not know.
    public static let currentVersion = 1
    /// Key of the encoded payload inside a WatchConnectivity user-info dictionary.
    public static let userInfoKey = "openstrain.watch-workout"

    public var version: Int
    /// Start, end, time zone, heart rate and energy. Scores are left empty.
    public var workout: Workout
    /// The sets logged on the watch, in order. Each carries the workout's id.
    public var sets: [WorkoutSet]
    /// Identifier of the workout the watch saved to Apple Health, when it saved one.
    public var healthKitUUID: String?

    public init(workout: Workout, sets: [WorkoutSet], healthKitUUID: String? = nil) {
        version = Self.currentVersion
        self.workout = workout
        self.sets = sets
        self.healthKitUUID = healthKitUUID
    }

    /// The dictionary to hand to `WCSession.transferUserInfo`.
    public func userInfo() throws -> [String: Any] {
        [Self.userInfoKey: try JSONEncoder().encode(self)]
    }

    /// Reads a payload back. Returns `nil` for a dictionary that is not a watch workout, cannot
    /// be decoded, has a version this build does not know, or is not a consistent strength workout.
    public static func decode(userInfo: [String: Any]) -> WatchWorkoutPayload? {
        guard let data = userInfo[userInfoKey] as? Data,
              let payload = try? JSONDecoder().decode(WatchWorkoutPayload.self, from: data),
              payload.version == currentVersion, payload.isConsistent else { return nil }
        return payload
    }

    /// A strength workout that ends after it starts, whose sets all belong to it.
    public var isConsistent: Bool {
        workout.type.isStrength && workout.end > workout.start && sets.allSatisfy { $0.workoutID == workout.id }
    }
}
