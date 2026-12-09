import CoreModels

extension DeviceProfile {
    /// Amazfit Helio Strap, through Zepp's Apple Health integration. Built and tested, switched
    /// off (`FEATURE_AMAZFIT_HELIO`) until a real owner sends a device report. The best
    /// candidate to switch on first.
    ///
    /// From firmware 3.3.10.3 Zepp writes one to three sleep HRV samples a night into Apple
    /// Health's SDNN type. That is sparse HRV: Recovery (Lite) with HRV added back at a reduced
    /// weight (spec §7.8b), on its own baseline. Route, metrics and how to verify:
    /// `docs/adapters/amazfit_helio.md`.
    public static let amazfitHelio = DeviceProfile(
        id: "amazfit_helio",
        displayName: "Amazfit Helio Strap",
        featureFlag: .amazfitHelio,
        expected: [.heartRate, .hrv, .restingHR, .steps, .sleep, .workouts],
        hrvMetric: .sdnn,
        hrvDensity: .sparse,
        rhrStrategy: .useDeviceRHR,
        defaultPriority: 0,
        matches: { $0.mentions("zepp") || $0.mentions("amazfit") || $0.mentions("helio") }
    )

    /// The four finished-but-disabled profiles, in matching order. Lane A's registry lists them
    /// between WHOOP and Apple Watch (`DeviceProfileRegistry.behindFlags`).
    public static let disabledInV1: [DeviceProfile] = [.fitbitAir, .garminCirqa, .noiseRep, .amazfitHelio]
}
