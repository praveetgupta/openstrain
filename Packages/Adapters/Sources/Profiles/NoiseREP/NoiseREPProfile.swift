import CoreModels

extension DeviceProfile {
    /// Noise REP Band, through NoiseFit's Apple Health integration. Built and tested, switched
    /// off (`FEATURE_NOISE_REP`) until a real owner sends a device report.
    ///
    /// Heart rate is sparse and sleep arrives as one block without awake segments, so every
    /// score from it is low confidence. NoiseFit 5.4.7 is reported to write HRV on iOS 27, but
    /// nobody has verified it on a device: the profile therefore ignores HRV and uses
    /// Recovery (Lite). `docs/adapters/noise_rep.md` says what to change once it is verified.
    /// The model is an assumption too: the REP Band, not the Luna ring.
    public static let noiseRep = DeviceProfile(
        id: "noise_rep",
        displayName: "Noise REP Band",
        featureFlag: .noiseRep,
        expected: [.heartRate, .sleep, .workouts],
        hrvMetric: nil,
        hrvDensity: .none,
        rhrStrategy: .computeFromOvernightHR,
        quirks: [.sleepWithoutAwake, .lowConfidence],
        defaultPriority: 0,
        matches: { $0.mentions("noisefit") || $0.mentions("noise rep") || $0.mentions("gonoise") }
    )
}
