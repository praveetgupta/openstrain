/// User-facing copy that must stay word-for-word consistent across screens (spec §11).
enum Copy {
    static let medicalDisclaimer =
        "Not a medical device. For general wellness and fitness only. "
        + "Scores are estimates and may differ from other devices."

    /// Shown wherever a Recovery (Lite) score appears (spec §7.8b).
    static let recoveryLite =
        "Recovery (Lite): based on resting heart rate, sleep and breathing. "
        + "Connect a device that shares HRV with Apple Health for full Recovery."
}
