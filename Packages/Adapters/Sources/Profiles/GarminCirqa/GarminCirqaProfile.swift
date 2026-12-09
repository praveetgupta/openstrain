import CoreModels

extension DeviceProfile {
    /// Garmin Cirqa, through Garmin Connect's Apple Health integration. Built and tested,
    /// switched off (`FEATURE_GARMIN_CIRQA`) until a real owner sends a device report.
    ///
    /// Garmin Connect writes no HRV and no resting heart rate to Apple Health, workout heart
    /// rate arrives only as a high and a low value, and data flows only while Garmin Connect
    /// syncs in the foreground. Recovery (Lite), with resting heart rate computed from the
    /// overnight heart rate. Route, metrics and how to verify: `docs/adapters/garmin_cirqa.md`.
    public static let garminCirqa = DeviceProfile(
        id: "garmin_cirqa",
        displayName: "Garmin Cirqa",
        featureFlag: .garminCirqa,
        expected: [.heartRate, .steps, .activeEnergy, .sleep, .workouts],
        hrvMetric: nil,
        hrvDensity: .none,
        rhrStrategy: .computeFromOvernightHR,
        quirks: [.workoutHROnlyMinMax, .needsCompanionForegroundSync],
        defaultPriority: 0,
        matches: { $0.mentions("garmin") }
    )
}
