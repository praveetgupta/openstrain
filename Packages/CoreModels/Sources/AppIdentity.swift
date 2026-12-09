import os

/// Identifiers shared by every module.
public enum AppIdentity {
    /// `os.Logger` subsystem. Device-test log capture filters on this value (docs/RUNBOOK.md §3).
    public static let logSubsystem = "com.praveetgupta.openstrain"

    /// A logger for one category, e.g. `AppIdentity.logger("sync")`.
    /// Log names and counts only. Never log health values or personal identifiers.
    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: logSubsystem, category: category)
    }
}
