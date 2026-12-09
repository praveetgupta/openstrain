import CoreModels

extension DeviceProfile {
    /// Fitbit Air, through the Google Health app's Apple Health integration. Built and tested,
    /// switched off (`FEATURE_FITBIT_AIR`) until a real owner sends a device report.
    ///
    /// It shares no HRV and no skin temperature with Apple Health, so Recovery (Lite).
    /// Route, metrics and how to verify: `docs/adapters/fitbit_air.md`.
    public static let fitbitAir = DeviceProfile(
        id: "fitbit_air",
        displayName: "Fitbit Air",
        featureFlag: .fitbitAir,
        expected: [.heartRate, .restingHR, .respiratoryRate, .spo2, .steps, .sleep, .workouts],
        hrvMetric: nil,
        hrvDensity: .none,
        rhrStrategy: .useDeviceRHR,
        defaultPriority: 0,
        matches: { $0.mentions("fitbit") || $0.mentions("google health") }
    )
}
