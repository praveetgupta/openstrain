import Foundation

/// Saves a strength workout logged in this app to Apple Health.
///
/// Only workouts logged here are ever written. Data that came from another device is never
/// written back (App Review guideline 5.1.3(ii)).
public protocol StrengthWorkoutExporting: Sendable {
    /// Returns the identifier of the saved Health workout, to keep as the workout's external id.
    /// Returns nil when Apple Health is unavailable or write access was not granted.
    func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String?
}

/// Used where Apple Health is not available: saves nothing and returns nil.
public struct NoHealthExport: StrengthWorkoutExporting {
    public init() {}

    public func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String? {
        nil
    }
}
