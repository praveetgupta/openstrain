import CoreModels
import Foundation
import GRDB

/// A sample type with its own table. Conformances are at the bottom of this file.
public protocol StorableSample: Hashable, Sendable {
    static var table: String { get }
    /// Column with the instant used for range queries.
    static var timeColumn: String { get }
    /// Every column except `source_id`, in the order of `values`.
    static var columns: [String] { get }
    /// True when a newer value for the same key replaces the stored one (day-keyed samples).
    /// False keeps the first value and ignores repeats (instant-keyed samples).
    static var replacesExisting: Bool { get }
    var values: [(any DatabaseValueConvertible)?] { get }
    init(row: Row) throws
}

extension StorableSample {
    public static var replacesExisting: Bool { false }
}

/// Stores and reads every point and interval sample type.
public struct SampleRepository: Sendable {
    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    /// Inserts samples from one source in a single transaction. Returns how many rows were written;
    /// repeats of an instant-keyed sample already stored for that source are skipped.
    @discardableResult
    public func insert<S: StorableSample>(_ samples: [S], sourceID: UUID) async throws -> Int {
        guard !samples.isEmpty else { return 0 }
        return try await database.writer.write { db in
            try Self.insert(samples, sourceID: sourceID, db: db)
        }
    }

    /// Records heart rate and its related beat series as a single transaction.
    public func insertHeartRate(_ samples: [HeartRateSample], beats: [RRInterval], sourceID: UUID) async throws {
        guard !samples.isEmpty || !beats.isEmpty else { return }
        try await database.writer.write { db in
            _ = try Self.insert(samples, sourceID: sourceID, db: db)
            _ = try Self.insert(beats, sourceID: sourceID, db: db)
        }
    }

    private static func insert<S: StorableSample>(_ samples: [S], sourceID: UUID, db: Database) throws -> Int {
        guard !samples.isEmpty else { return 0 }
        let columns = ["source_id"] + S.columns
        let verb = S.replacesExisting ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        let placeholders = columns.map { _ in "?" }.joined(separator: ", ")
        let statement = try db.cachedStatement(
            sql: "\(verb) INTO \(S.table) (\(columns.joined(separator: ", "))) VALUES (\(placeholders))"
        )
        let source: (any DatabaseValueConvertible)? = sourceID.uuidString
        var written = 0
        for sample in samples {
            try statement.execute(arguments: StatementArguments([source] + sample.values))
            written += db.changesCount
        }
        return written
    }

    /// Samples with `from <= time < to`, oldest first, optionally from one source only.
    public func fetch<S: StorableSample>(
        _ type: S.Type = S.self,
        from: Date,
        to: Date,
        sourceID: UUID? = nil
    ) async throws -> [Sourced<S>] {
        try await database.writer.read { db in
            var sql = "SELECT * FROM \(S.table) WHERE \(S.timeColumn) >= ? AND \(S.timeColumn) < ?"
            var arguments: [(any DatabaseValueConvertible)?] = [from.unix, to.unix]
            if let sourceID {
                sql += " AND source_id = ?"
                arguments.append(sourceID.uuidString)
            }
            sql += " ORDER BY \(S.timeColumn)"
            return try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)).map { row in
                Sourced(sourceID: try row.uuid("source_id", table: S.table), value: try S(row: row))
            }
        }
    }

    public func count<S: StorableSample>(_ type: S.Type) async throws -> Int {
        try await database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(S.table)") ?? 0
        }
    }

    /// Earliest and latest stored instant of a sample type. Nil when the table is empty.
    public func timeRange<S: StorableSample>(_ type: S.Type) async throws -> ClosedRange<Date>? {
        try await database.writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT MIN(\(S.timeColumn)) AS lo, MAX(\(S.timeColumn)) AS hi FROM \(S.table)"),
                  let low = row.optionalDate("lo"), let high = row.optionalDate("hi")
            else { return nil }
            return low...high
        }
    }
}

// MARK: - Conformances

extension HeartRateSample: StorableSample {
    public static let table = "hr_sample"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "bpm", "context"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, bpm, context.rawValue] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), bpm: row["bpm"], context: try row.raw("context", table: Self.table))
    }
}

extension HRVSample: StorableSample {
    public static let table = "hrv_sample"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "value_ms", "metric", "context"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, valueMs, metric.rawValue, context.rawValue] }

    public init(row: Row) throws {
        self.init(
            timestamp: row.date("ts"),
            valueMs: row["value_ms"],
            metric: try row.raw("metric", table: Self.table),
            context: try row.raw("context", table: Self.table)
        )
    }
}

extension RRInterval: StorableSample {
    public static let table = "rr_interval"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "ms"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, ms] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), ms: row["ms"])
    }
}

extension RestingHeartRate: StorableSample {
    public static let table = "resting_hr"
    public static let timeColumn = "ts"
    public static let columns = ["day", "ts", "bpm", "method"]
    public static let replacesExisting = true
    public var values: [(any DatabaseValueConvertible)?] { [day.description, timestamp.unix, bpm, method.rawValue] }

    public init(row: Row) throws {
        self.init(
            day: try row.day("day", table: Self.table),
            timestamp: row.date("ts"),
            bpm: row["bpm"],
            method: try row.raw("method", table: Self.table)
        )
    }
}

extension RespiratoryRateSample: StorableSample {
    public static let table = "resp_rate"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "brpm", "context"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, breathsPerMinute, context.rawValue] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), breathsPerMinute: row["brpm"], context: try row.raw("context", table: Self.table))
    }
}

extension SpO2Sample: StorableSample {
    public static let table = "spo2"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "pct"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, percent] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), percent: row["pct"])
    }
}

extension WristTemperatureSample: StorableSample {
    public static let table = "wrist_temp"
    public static let timeColumn = "ts"
    public static let columns = ["day", "ts", "celsius", "kind"]
    public static let replacesExisting = true
    public var values: [(any DatabaseValueConvertible)?] { [day.description, timestamp.unix, celsius, kind.rawValue] }

    public init(row: Row) throws {
        self.init(
            day: try row.day("day", table: Self.table),
            timestamp: row.date("ts"),
            celsius: row["celsius"],
            kind: try row.raw("kind", table: Self.table)
        )
    }
}

extension VO2MaxSample: StorableSample {
    public static let table = "vo2max"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "value"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, mlPerKgMin] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), mlPerKgMin: row["value"])
    }
}

extension StepCountSample: StorableSample {
    public static let table = "steps"
    public static let timeColumn = "ts_start"
    public static let columns = ["ts_start", "ts_end", "count"]
    public var values: [(any DatabaseValueConvertible)?] { [start.unix, end.unix, count] }

    public init(row: Row) throws {
        self.init(start: row.date("ts_start"), end: row.date("ts_end"), count: row["count"])
    }
}

extension ActiveEnergySample: StorableSample {
    public static let table = "active_energy"
    public static let timeColumn = "ts_start"
    public static let columns = ["ts_start", "ts_end", "kcal"]
    public var values: [(any DatabaseValueConvertible)?] { [start.unix, end.unix, kilocalories] }

    public init(row: Row) throws {
        self.init(start: row.date("ts_start"), end: row.date("ts_end"), kilocalories: row["kcal"])
    }
}

extension BodyMassSample: StorableSample {
    public static let table = "body_mass"
    public static let timeColumn = "ts"
    public static let columns = ["ts", "kg"]
    public var values: [(any DatabaseValueConvertible)?] { [timestamp.unix, kilograms] }

    public init(row: Row) throws {
        self.init(timestamp: row.date("ts"), kilograms: row["kg"])
    }
}
