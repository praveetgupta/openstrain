import CoreModels
import Foundation
import GRDB

/// One cycle with the metrics computed for it.
public struct DailySummary: Hashable, Sendable {
    public let cycle: Cycle
    public let metrics: DailyMetrics

    public init(cycle: Cycle, metrics: DailyMetrics) {
        self.cycle = cycle
        self.metrics = metrics
    }
}

/// Cycles (physiological days), their computed metrics and the rolling baselines.
public struct DailyRepository: Sendable {
    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    // MARK: Cycles

    /// Adds or updates the cycle of a wake day. There is one cycle per wake day: saving another
    /// cycle for the same day updates the stored one and keeps its id. Returns the stored cycle.
    @discardableResult
    public func save(_ cycle: Cycle) async throws -> Cycle {
        try await database.writer.write { db in try Self.write(cycle, db: db) }
    }

    /// Stores scored days and baselines in one transaction (a full rescore writes hundreds of rows).
    /// Returns the days with the ids of their stored cycles.
    ///
    /// - Parameter replacingAll: a full rescore passes true: every stored daily metric and baseline
    ///   is removed first, so nothing is left over from a day or a source that is no longer scored.
    ///   Cycles stay, because journal answers refer to them.
    @discardableResult
    public func saveScored(_ days: [DailySummary], baselines: [Baseline], replacingAll: Bool = false) async throws -> [DailySummary] {
        try await database.writer.write { db in
            if replacingAll {
                try db.execute(sql: "DELETE FROM daily_metrics")
                try db.execute(sql: "DELETE FROM baseline")
            }
            var stored: [DailySummary] = []
            for day in days {
                let cycle = try Self.write(day.cycle, db: db)
                var metrics = day.metrics
                metrics.cycleID = cycle.id
                try Self.write(metrics, db: db)
                stored.append(DailySummary(cycle: cycle, metrics: metrics))
            }
            for baseline in baselines {
                try Self.write(baseline, db: db)
            }
            return stored
        }
    }

    private static func write(_ cycle: Cycle, db: Database) throws -> Cycle {
        var stored = cycle
        let day = cycle.wakeDay.description
        if let existing = try String.fetchOne(db, sql: "SELECT id FROM cycle WHERE wake_day = ?", arguments: [day]),
           let existingID = UUID(uuidString: existing) {
            stored.id = existingID
        }
        try db.execute(
            sql: """
            INSERT INTO cycle (id, wake_day, start, "end", tz) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET start = excluded.start, "end" = excluded."end", tz = excluded.tz
            """,
            arguments: [stored.id.uuidString, stored.wakeDay.description, stored.start.unix, stored.end?.unix, stored.timeZoneID]
        )
        return stored
    }

    public func cycle(wakeDay: LocalDay) async throws -> Cycle? {
        try await database.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM cycle WHERE wake_day = ?", arguments: [wakeDay.description]).map(Self.cycle)
        }
    }

    /// Cycles with `from <= wakeDay <= to`, oldest first.
    public func cycles(from: LocalDay, to: LocalDay) async throws -> [Cycle] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM cycle WHERE wake_day >= ? AND wake_day <= ? ORDER BY wake_day",
                arguments: [from.description, to.description]
            ).map(Self.cycle)
        }
    }

    // MARK: Daily metrics

    /// Adds or replaces the metrics of a cycle.
    public func save(_ metrics: DailyMetrics) async throws {
        try await database.writer.write { db in try Self.write(metrics, db: db) }
    }

    private static func write(_ metrics: DailyMetrics, db: Database) throws {
        try db.execute(
            sql: """
            INSERT OR REPLACE INTO daily_metrics (cycle_id, hrv_ms, hrv_metric, rhr, resp_rate, spo2, temp_delta,
                sleep_need_s, sleep_actual_s, sleep_performance, sleep_consistency, sleep_debt_s, recovery,
                recovery_mode, day_strain, cardio_load, muscular_load, stress_avg, calories, steps,
                source_profile_id, computed_at, algo_version)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                metrics.cycleID.uuidString, metrics.hrvMs, metrics.hrvMetric?.rawValue, metrics.restingHeartRate,
                metrics.respiratoryRate, metrics.spo2Percent, metrics.temperatureDeltaCelsius,
                metrics.sleepNeedSeconds, metrics.sleepActualSeconds, metrics.sleepPerformance,
                metrics.sleepConsistency, metrics.sleepDebtSeconds, metrics.recovery,
                metrics.recoveryMode?.rawValue, metrics.dayStrain, metrics.cardioLoad, metrics.muscularLoad,
                metrics.stressAverage, metrics.kilocalories, metrics.steps, metrics.sourceProfileID,
                metrics.computedAt.unix, metrics.algoVersion
            ]
        )
    }

    /// Cycles with metrics for `from <= wakeDay <= to`, oldest first. Cycles without metrics are left out.
    public func summaries(from: LocalDay, to: LocalDay) async throws -> [DailySummary] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT c.id, c.wake_day, c.start, c."end", c.tz, m.* FROM cycle c
                JOIN daily_metrics m ON m.cycle_id = c.id
                WHERE c.wake_day >= ? AND c.wake_day <= ? ORDER BY c.wake_day
                """,
                arguments: [from.description, to.description]
            ).map(Self.summary)
        }
    }

    /// The newest cycle that has metrics: what the Today screen shows from cache.
    public func latestSummary() async throws -> DailySummary? {
        try await database.writer.read { db in
            try Row.fetchOne(
                db,
                sql: """
                SELECT c.id, c.wake_day, c.start, c."end", c.tz, m.* FROM cycle c
                JOIN daily_metrics m ON m.cycle_id = c.id ORDER BY c.wake_day DESC LIMIT 1
                """
            ).map(Self.summary)
        }
    }

    // MARK: Imported scores

    /// Adds or replaces imported scores, one row per (day, source).
    public func save(_ scores: [ImportedDayScore]) async throws {
        guard !scores.isEmpty else { return }
        try await database.writer.write { db in
            for score in scores {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO imported_score (day, source, recovery, day_strain, sleep_performance) VALUES (?, ?, ?, ?, ?)",
                    arguments: [score.day.description, score.source.rawValue, score.recovery, score.dayStrain, score.sleepPerformance]
                )
            }
        }
    }

    /// Imported scores with `from <= day <= to`, oldest first.
    public func importedScores(from: LocalDay, to: LocalDay, source: SourceKind) async throws -> [ImportedDayScore] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM imported_score WHERE source = ? AND day >= ? AND day <= ? ORDER BY day",
                arguments: [source.rawValue, from.description, to.description]
            ).map { row in
                ImportedDayScore(
                    day: try row.day("day", table: "imported_score"),
                    source: try row.raw("source", table: "imported_score"),
                    recovery: row["recovery"],
                    dayStrain: row["day_strain"],
                    sleepPerformance: row["sleep_performance"]
                )
            }
        }
    }

    // MARK: Baselines

    /// Adds or replaces a baseline for its (metric, source, HRV metric, as-of day).
    public func save(_ baseline: Baseline) async throws {
        try await database.writer.write { db in try Self.write(baseline, db: db) }
    }

    private static func write(_ baseline: Baseline, db: Database) throws {
        try db.execute(
            sql: """
            INSERT OR REPLACE INTO baseline (metric, source_id, hrv_metric, as_of, window_days, mean, sd, n)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                baseline.metric.rawValue, baseline.sourceID?.uuidString ?? "", baseline.hrvMetric?.rawValue ?? "",
                baseline.asOf.description, baseline.windowDays, baseline.mean, baseline.sd, baseline.sampleCount
            ]
        )
    }

    /// The newest baseline of a metric on or before a day, for one source and HRV metric.
    public func baseline(
        _ metric: BaselineMetric,
        sourceID: UUID?,
        hrvMetric: HRVMetric? = nil,
        onOrBefore day: LocalDay
    ) async throws -> Baseline? {
        try await database.writer.read { db in
            try Row.fetchOne(
                db,
                sql: """
                SELECT * FROM baseline WHERE metric = ? AND source_id = ? AND hrv_metric = ? AND as_of <= ?
                ORDER BY as_of DESC LIMIT 1
                """,
                arguments: [metric.rawValue, sourceID?.uuidString ?? "", hrvMetric?.rawValue ?? "", day.description]
            ).map(Self.baseline)
        }
    }

    // MARK: Row mapping

    /// Every stored baseline of a metric with `from <= asOf <= to`, oldest first.
    public func baselines(_ metric: BaselineMetric, from: LocalDay, to: LocalDay) async throws -> [Baseline] {
        try await database.writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM baseline WHERE metric = ? AND as_of >= ? AND as_of <= ? ORDER BY as_of",
                arguments: [metric.rawValue, from.description, to.description]
            ).map(Self.baseline)
        }
    }

    private static func baseline(_ row: Row) throws -> Baseline {
        Baseline(
            metric: try row.raw("metric", table: "baseline"),
            sourceID: row.optionalUUID("source_id"),
            hrvMetric: row.optionalRaw("hrv_metric"),
            windowDays: row["window_days"],
            mean: row["mean"],
            sd: row["sd"],
            sampleCount: row["n"],
            asOf: try row.day("as_of", table: "baseline")
        )
    }

    private static func cycle(_ row: Row) throws -> Cycle {
        Cycle(
            id: try row.uuid("id", table: "cycle"),
            start: row.date("start"),
            end: row.optionalDate("end"),
            wakeDay: try row.day("wake_day", table: "cycle"),
            timeZoneID: row["tz"]
        )
    }

    private static func summary(_ row: Row) throws -> DailySummary {
        let cycle = try cycle(row)
        var metrics = DailyMetrics(cycleID: cycle.id, computedAt: row.date("computed_at"), algoVersion: row["algo_version"])
        metrics.hrvMs = row["hrv_ms"]
        metrics.hrvMetric = row.optionalRaw("hrv_metric")
        metrics.restingHeartRate = row["rhr"]
        metrics.respiratoryRate = row["resp_rate"]
        metrics.spo2Percent = row["spo2"]
        metrics.temperatureDeltaCelsius = row["temp_delta"]
        metrics.sleepNeedSeconds = row["sleep_need_s"]
        metrics.sleepActualSeconds = row["sleep_actual_s"]
        metrics.sleepPerformance = row["sleep_performance"]
        metrics.sleepConsistency = row["sleep_consistency"]
        metrics.sleepDebtSeconds = row["sleep_debt_s"]
        metrics.recovery = row["recovery"]
        metrics.recoveryMode = row.optionalRaw("recovery_mode")
        metrics.dayStrain = row["day_strain"]
        metrics.cardioLoad = row["cardio_load"]
        metrics.muscularLoad = row["muscular_load"]
        metrics.stressAverage = row["stress_avg"]
        metrics.kilocalories = row["calories"]
        metrics.steps = row["steps"]
        metrics.sourceProfileID = row["source_profile_id"]
        return DailySummary(cycle: cycle, metrics: metrics)
    }
}
