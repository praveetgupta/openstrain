import CoreModels
import Foundation
import GRDB

/// The user profile, key-value settings and adapter sync cursors.
public struct ProfileRepository: Sendable {
    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    /// The stored profile. Nil until onboarding has saved one.
    public func profile() async throws -> UserProfile? {
        try await database.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM user_profile WHERE id = 1").map { row in
                UserProfile(
                    sexForFormulas: try row.raw("sex_for_formulas", table: "user_profile"),
                    birthYear: row["birth_year"],
                    heightCm: row["height_cm"],
                    weightKg: row["weight_kg"],
                    maxHeartRateOverride: row["hr_max_override"],
                    restingHeartRateOverride: row["hr_rest_override"],
                    sleepBaselineOverrideSeconds: row["sleep_baseline_override_s"],
                    units: try row.raw("units", table: "user_profile")
                )
            }
        }
    }

    public func save(_ profile: UserProfile) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: """
                INSERT OR REPLACE INTO user_profile (id, sex_for_formulas, birth_year, height_cm, weight_kg,
                    hr_max_override, hr_rest_override, sleep_baseline_override_s, units)
                VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    profile.sexForFormulas.rawValue, profile.birthYear, profile.heightCm, profile.weightKg,
                    profile.maxHeartRateOverride, profile.restingHeartRateOverride,
                    profile.sleepBaselineOverrideSeconds, profile.units.rawValue
                ]
            )
        }
    }

    public func setting(_ key: String) async throws -> String? {
        try await database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [key])
        }
    }

    /// Stores a setting. Pass nil to remove it.
    public func setSetting(_ key: String, to value: String?) async throws {
        try await database.writer.write { db in
            if let value {
                try db.execute(sql: "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", arguments: [key, value])
            } else {
                try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [key])
            }
        }
    }

    /// The saved resume point of one adapter and data type (for Apple Health, an encoded anchor).
    public func syncCursor(adapter: SourceKind, dataType: DataType) async throws -> Data? {
        try await database.writer.read { db in
            try Data.fetchOne(
                db,
                sql: "SELECT anchor FROM sync_cursor WHERE adapter = ? AND data_type = ?",
                arguments: [adapter.rawValue, dataType.rawValue]
            )
        }
    }

    /// Stores a resume point. Pass nil to forget it, which makes the next sync start over.
    public func setSyncCursor(_ data: Data?, adapter: SourceKind, dataType: DataType) async throws {
        try await database.writer.write { db in
            if let data {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO sync_cursor (adapter, data_type, anchor) VALUES (?, ?, ?)",
                    arguments: [adapter.rawValue, dataType.rawValue, data]
                )
            } else {
                try db.execute(
                    sql: "DELETE FROM sync_cursor WHERE adapter = ? AND data_type = ?",
                    arguments: [adapter.rawValue, dataType.rawValue]
                )
            }
        }
    }
}
