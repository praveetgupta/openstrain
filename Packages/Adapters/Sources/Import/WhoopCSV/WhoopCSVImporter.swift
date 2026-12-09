import CoreModels
import Foundation

/// Imports the member's own WHOOP data export (the CSV files inside the zip the WHOOP app
/// produces): `physiological_cycles.csv`, `sleeps.csv` and `workouts.csv`.
///
/// Two kinds of output, kept apart on purpose (spec §6.2):
/// - `records`: raw physiology (resting heart rate, HRV, breathing rate, blood oxygen, skin
///   temperature, sleep durations, workouts) as normalised records with source `whoop_export`.
///   These may seed our baselines.
/// - `whoopDays` and `whoopWorkoutStrain`: WHOOP's own scores. They are only ever plotted,
///   labelled "WHOOP (imported)", and never enter our scores.
///
/// Headers are matched by the words they contain, so a renamed or reordered column still
/// imports. The export has no stage timeline, only minutes per stage: the stage intervals of an
/// imported sleep are laid end to end to carry those totals, and their order means nothing.
public enum WhoopCSVImporter {
    public enum FileKind: String, Sendable {
        case cycles, sleeps, workouts
    }

    public enum ImportError: Error, Equatable {
        /// Not UTF-8 text, or no header row.
        case unreadable
        /// The header row is not one of the three WHOOP files this importer knows.
        case unknownFile
    }

    /// WHOOP's own numbers for one physiological day.
    public struct WhoopDay: Hashable, Sendable {
        /// The local date the cycle's sleep ended (the wake date), else the date the cycle started.
        public var day: LocalDay
        public var recoveryPercent: Double?
        public var dayStrain: Double?
        public var sleepPerformancePercent: Double?
    }

    public struct Result: Equatable, Sendable {
        public var kind: FileKind
        public var records: [NormalizedRecord]
        public var whoopDays: [WhoopDay]
        /// WHOOP's Activity Strain per imported workout, keyed by the record's `externalID`.
        public var whoopWorkoutStrain: [String: Double]
        /// Rows without a usable start time.
        public var skippedRows: Int
    }

    public static let origin = RecordOrigin(kind: .whoopExport, sourceName: "WHOOP (imported)")

    public static func importFile(_ data: Data) throws -> Result {
        guard let text = String(data: data, encoding: .utf8) else { throw ImportError.unreadable }
        return try importFile(text: text)
    }

    public static func importFile(text: String) throws -> Result {
        let table = CSVTable(text: text)
        guard !table.headers.isEmpty else { throw ImportError.unreadable }
        guard let kind = kind(of: table) else { throw ImportError.unknownFile }
        var result = Result(kind: kind, records: [], whoopDays: [], whoopWorkoutStrain: [:], skippedRows: 0)
        for row in table.rows {
            let imported: Bool
            switch kind {
            case .cycles: imported = importCycle(row, table, into: &result)
            case .sleeps: imported = importSleep(row, table, into: &result)
            case .workouts: imported = importWorkout(row, table, into: &result)
            }
            if !imported { result.skippedRows += 1 }
        }
        return result
    }

    static func kind(of table: CSVTable) -> FileKind? {
        if table.column(containing: "workout", "start") != nil { return .workouts }
        if table.column(containing: "recovery score") != nil || table.column(containing: "day strain") != nil {
            return .cycles
        }
        if table.column(containing: "sleep onset") != nil { return .sleeps }
        return nil
    }

    // MARK: - Rows

    private static func importCycle(_ row: [String], _ table: CSVTable, into result: inout Result) -> Bool {
        let zone = WhoopTime.zone(table.value(table.column(containing: "timezone"), in: row))
        guard let start = WhoopTime.date(table.value(table.column(containing: "cycle start"), in: row), zone) else {
            return false
        }
        let wake = WhoopTime.date(table.value(table.column(containing: "wake onset"), in: row), zone)
        let moment = wake ?? start
        let day = LocalDay(date: moment, timeZone: zone)
        let id = "whoop:cycle:\(Int(start.timeIntervalSince1970))"
        func add(_ suffix: String, _ payload: NormalizedRecord.Payload) {
            result.records.append(NormalizedRecord(origin: origin, externalID: "\(id):\(suffix)", payload: payload))
        }
        if let bpm = table.number(table.column(containing: "resting heart rate"), in: row), bpm > 0 {
            add("rhr", .restingHR(RestingHeartRate(day: day, timestamp: moment, bpm: bpm, method: .device)))
        }
        if let rmssd = table.number(table.column(containing: "heart rate variability"), in: row), rmssd > 0 {
            add("hrv", .hrv(HRVSample(timestamp: moment, valueMs: rmssd, metric: .rmssd, context: .sleep)))
        }
        if let breaths = table.number(table.column(containing: "respiratory rate"), in: row), breaths > 0 {
            add("respiration", .respiratoryRate(RespiratoryRateSample(timestamp: moment, breathsPerMinute: breaths, context: .sleep)))
        }
        if let percent = table.number(table.column(containing: "blood oxygen"), in: row), percent > 0 {
            add("spo2", .spo2(SpO2Sample(timestamp: moment, percent: percent)))
        }
        if let celsius = table.number(table.column(containing: "skin temp"), in: row), celsius > 0 {
            add("temperature", .wristTemperature(WristTemperatureSample(day: day, timestamp: moment, celsius: celsius, kind: .absolute)))
        }
        let whoopDay = WhoopDay(
            day: day,
            recoveryPercent: table.number(table.column(containing: "recovery score"), in: row),
            dayStrain: table.number(table.column(containing: "day strain"), in: row),
            sleepPerformancePercent: table.number(table.column(containing: "sleep performance"), in: row)
        )
        if whoopDay.recoveryPercent != nil || whoopDay.dayStrain != nil || whoopDay.sleepPerformancePercent != nil {
            result.whoopDays.append(whoopDay)
        }
        return true
    }

    private static func importSleep(_ row: [String], _ table: CSVTable, into result: inout Result) -> Bool {
        let zone = WhoopTime.zone(table.value(table.column(containing: "timezone"), in: row))
        guard let onset = WhoopTime.date(table.value(table.column(containing: "sleep onset"), in: row), zone) else {
            return false
        }
        func minutes(_ words: String...) -> TimeInterval {
            let index = table.headers.firstIndex { header in words.allSatisfy(header.lowercased().contains) }
            return max(0, table.number(index, in: row) ?? 0) * 60
        }
        let staged: [(SleepStage, TimeInterval)] = [
            (.light, minutes("light")), (.deep, minutes("deep")), (.rem, minutes("rem")), (.awake, minutes("awake"))
        ]
        var blocks = staged.filter { $0.1 > 0 }
        if !blocks.contains(where: { $0.0.isAsleep }) {
            let asleep = minutes("asleep duration")
            if asleep > 0 { blocks.insert((.asleepUnspecified, asleep), at: 0) }
        }
        var cursor = onset
        let stages = blocks.map { stage, duration -> SleepStageInterval in
            defer { cursor = cursor.addingTimeInterval(duration) }
            return SleepStageInterval(start: cursor, end: cursor.addingTimeInterval(duration), stage: stage)
        }
        let wake = WhoopTime.date(table.value(table.column(containing: "wake onset"), in: row), zone)
        let end = max(wake ?? cursor, cursor)
        guard end > onset else { return false }
        let nap = table.value(table.column(containing: "nap"), in: row)?.lowercased()
        let session = SleepSession(
            start: onset, end: end, timeZoneID: zone.identifier, isNap: nap == "true" || nap == "yes" || nap == "1",
            stages: stages
        )
        result.records.append(NormalizedRecord(
            origin: origin, externalID: "whoop:sleep:\(Int(onset.timeIntervalSince1970))", payload: .sleep(session)
        ))
        return true
    }

    private static func importWorkout(_ row: [String], _ table: CSVTable, into result: inout Result) -> Bool {
        let zone = WhoopTime.zone(table.value(table.column(containing: "timezone"), in: row))
        guard let start = WhoopTime.date(table.value(table.column(containing: "workout", "start"), in: row), zone),
              let end = WhoopTime.date(table.value(table.column(containing: "workout", "end"), in: row), zone),
              end > start else { return false }
        let id = "whoop:workout:\(Int(start.timeIntervalSince1970))"
        let name = table.value(table.column(containing: "activity name"), in: row) ?? ""
        let workout = Workout(
            start: start, end: end, timeZoneID: zone.identifier, type: workoutType(name),
            averageHeartRate: table.number(table.column(containing: "average hr"), in: row),
            maxHeartRate: table.number(table.column(containing: "max hr"), in: row),
            kilocalories: table.number(table.column(containing: "energy burned"), in: row),
            notes: name.isEmpty ? nil : name
        )
        result.records.append(NormalizedRecord(origin: origin, externalID: id, payload: .workout(workout)))
        if let strain = table.number(table.column(containing: "activity strain"), in: row) {
            result.whoopWorkoutStrain[id] = strain
        }
        return true
    }

    /// WHOOP's activity name as one of our workout types. Unknown names become `.other` and
    /// keep their name in the workout's notes.
    static func workoutType(_ name: String) -> WorkoutType {
        let lowered = name.lowercased()
        let table: [(String, WorkoutType)] = [
            ("functional", .functionalStrength), ("weightlifting", .strength), ("strength", .strength),
            ("powerlifting", .strength), ("running", .running), ("walking", .walking), ("hiking", .hiking),
            ("cycling", .cycling), ("spin", .cycling), ("swimming", .swimming), ("rowing", .rowing),
            ("elliptical", .elliptical), ("hiit", .hiit), ("yoga", .yoga), ("pilates", .pilates), ("dance", .dance),
            ("stair", .stairClimbing), ("tennis", .racketSport), ("squash", .racketSport), ("badminton", .racketSport),
            ("soccer", .teamSport), ("football", .teamSport), ("basketball", .teamSport), ("cricket", .teamSport)
        ]
        return table.first { lowered.contains($0.0) }?.1 ?? .other
    }
}

/// The export writes local wall-clock times (`2026-12-01 23:10:00`) next to a zone column
/// (`UTC+05:30`).
enum WhoopTime {
    /// `UTC+05:30`, `UTC-05:00`, `+0530` or `Z`. Anything unreadable is treated as UTC.
    static func zone(_ text: String?) -> TimeZone {
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        guard var rest = text?.uppercased().replacingOccurrences(of: "UTC", with: "")
            .replacingOccurrences(of: "GMT", with: ""), !rest.isEmpty, rest != "Z" else { return utc }
        let sign = rest.hasPrefix("-") ? -1 : 1
        rest.removeAll { $0 == "+" || $0 == "-" || $0 == ":" }
        guard let value = Int(rest), rest.count == 4 || rest.count <= 2 else { return utc }
        let (hours, minutes) = rest.count == 4 ? (value / 100, value % 100) : (value, 0)
        return TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60)) ?? utc
    }

    static func date(_ text: String?, _ zone: TimeZone) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
