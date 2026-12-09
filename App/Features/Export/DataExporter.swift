import CoreModels
import Foundation
import Scoring
import Storage

/// Writes everything the app stores about the user into a folder of CSV and JSON files and zips
/// it for the share sheet. The format is described by `ExportReadme`, which is part of the export.
struct DataExporter: Sendable {
    struct Summary: Equatable, Sendable {
        var days = 0
        var sampleRows = 0
        /// Paths of the written files, relative to the export folder, sorted.
        var files: [String] = []
        var folder: URL
        /// The zip to share. Nil when zipping failed; the folder is still complete.
        var archive: URL?
    }

    /// Database tables that are left out on purpose, with the reason. Every other table must be
    /// in the export; a test fails when a new table is in neither list.
    static let tablesNotExported: [String: String] = [
        "baseline": "derived from the samples and recomputed",
        "muscle_stimulus": "derived from the logged sets",
        "muscle_fatigue": "derived from the logged sets",
        "settings": "internal switches of the app, and a workout still in progress, which is exported once it is finished",
        "sync_cursor": "internal resume points for syncing",
        "menstrual_flow": "never read or written in this version"
    ]

    /// Database tables and the exported file each one ends up in.
    static let tablesExported: [String: String] = [
        "cycle": "daily_metrics.csv", "daily_metrics": "daily_metrics.csv",
        "hr_sample": "samples/heart_rate.csv", "hrv_sample": "samples/hrv.csv", "rr_interval": "samples/rr_intervals.csv",
        "resting_hr": "samples/resting_hr.csv", "resp_rate": "samples/respiratory_rate.csv", "spo2": "samples/spo2.csv",
        "wrist_temp": "samples/wrist_temperature.csv", "vo2max": "samples/vo2max.csv", "steps": "samples/steps.csv",
        "active_energy": "samples/active_energy.csv", "body_mass": "samples/body_mass.csv",
        "sleep_session": "samples/sleep_stages.csv", "sleep_stage": "samples/sleep_stages.csv",
        "workout": "samples/workouts.csv", "workout_set": "samples/strength_sets.csv",
        "routine": "routines.json", "routine_item": "routines.json", "personal_record": "personal_records.csv",
        "journal_question": "journal.csv", "journal_entry": "journal.csv", "imported_score": "imported_scores.csv",
        "source": "sources.csv", "user_profile": "profile.json"
    ]

    /// Exports live here until the next export or the next launch removes them.
    static var workingDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OpenStrainExport", isDirectory: true)
    }

    /// Removes earlier exports, so health data does not linger in the temporary folder.
    static func removeOldExports() {
        try? FileManager.default.removeItem(at: workingDirectory)
    }

    let services: AppServices

    func export(now: Date = Date(), into parent: URL = DataExporter.workingDirectory, timeZone: TimeZone = .current) async throws -> Summary {
        let files = FileManager.default
        if parent == Self.workingDirectory { Self.removeOldExports() }
        let name = "OpenStrain-export-\(LocalDay(date: now, timeZone: timeZone).description)"
        let folder = parent.appendingPathComponent(name, isDirectory: true)
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder.appendingPathComponent("samples"), withIntermediateDirectories: true)
        var summary = Summary(folder: folder)

        let sources = try await services.sources.all()
        var sourceIndex: [UUID: Int] = [:]
        for (index, source) in sources.enumerated() {
            sourceIndex[source.id] = index + 1
        }
        let allDays = LocalDay(year: 1970, month: 1, day: 1)...LocalDay(year: 9999, month: 1, day: 1)
        let cycles = try await services.daily.cycles(from: allDays.lowerBound, to: allDays.upperBound)
        let dayOfCycle = Dictionary(cycles.map { ($0.id, $0.wakeDay) }, uniquingKeysWith: { first, _ in first })

        // Daily metrics, with the morning check-in of each day.
        var checkIns: [LocalDay: DailyExport.CheckIn] = [:]
        for entry in try await services.journal.entries(questionID: JournalDefaults.readiness.id) {
            if let day = dayOfCycle[entry.cycleID] { checkIns[day, default: .init()].readiness = Int(entry.value) }
        }
        for entry in try await services.journal.entries(questionID: JournalDefaults.soreness.id) {
            if let day = dayOfCycle[entry.cycleID] { checkIns[day, default: .init()].soreness = Int(entry.value) }
        }
        let days = try await services.dayScores(now: now)
        let daily = DailyExport.table(days: days, checkIns: checkIns)
        summary.days = days.count
        try write(daily.csv, to: "daily_metrics.csv", in: folder)
        try write(daily.json, to: "daily_metrics.json", in: folder)

        summary.sampleRows = try await writeSamples(into: folder, sourceIndex: sourceIndex)
        try await writeSleep(into: folder, sourceIndex: sourceIndex)
        try await writeWorkouts(into: folder, sourceIndex: sourceIndex)

        // Journal, imported scores, sources, profile.
        var journal = ExportTable(columns: ["date", "question", "value"])
        for question in try await services.journal.questions() {
            for entry in try await services.journal.entries(questionID: question.id) {
                guard let day = dayOfCycle[entry.cycleID] else { continue }
                journal.rows.append([.text(day.description), .text(question.text), .number(entry.value, decimals: 0)])
            }
        }
        journal.rows.sort { $0[0].csv < $1[0].csv }
        try write(journal.csv, to: "journal.csv", in: folder)

        var imported = ExportTable(columns: ["date", "source", "recovery", "day_strain", "sleep_performance"])
        imported.rows = try await services.daily
            .importedScores(from: allDays.lowerBound, to: allDays.upperBound, source: .whoopExport)
            .map { score in
                [
                    .text(score.day.description), .text(score.source.rawValue), .number(score.recovery, decimals: 0),
                    .number(score.dayStrain, decimals: 1), .number(score.sleepPerformance.map { $0 * 100 }, decimals: 0)
                ]
            }
        try write(imported.csv, to: "imported_scores.csv", in: folder)

        var sourceTable = ExportTable(columns: ["source", "name", "kind", "profile", "priority", "connected_at"])
        sourceTable.rows = sources.enumerated().map { index, source in
            [
                .integer(index + 1), .text(source.origin.sourceName ?? source.origin.deviceName), .text(source.kind.rawValue),
                .text(source.profileID), .integer(source.priority), .instant(source.connectedAt)
            ]
        }
        try write(sourceTable.csv, to: "sources.csv", in: folder)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let profile = try await services.profile.profile() ?? UserProfile()
        try encoder.encode(profile).write(to: folder.appendingPathComponent("profile.json"))

        let algoVersion = try ScoringConfig.bundled().algoVersion
        try write(ExportReadme.text(appVersion: AppBuild.versionDescription, algoVersion: algoVersion, exportedAt: now), to: "README.txt", in: folder)

        summary.files = Self.relativeFiles(in: folder)
        let archive = parent.appendingPathComponent(name + ".zip")
        do {
            try Self.zip(folder, to: archive)
            summary.archive = archive
        } catch {
            AppIdentity.logger("export").error("zipping the export failed: \(String(describing: error), privacy: .public)")
        }
        AppIdentity.logger("export").info("export written: \(summary.files.count, privacy: .public) files, \(summary.days, privacy: .public) days")
        return summary
    }

    // MARK: Samples

    private func writeSamples(into folder: URL, sourceIndex: [UUID: Int]) async throws -> Int {
        func source(_ id: UUID) -> ExportValue { .integer(sourceIndex[id]) }
        var rows = 0
        rows += try await writeSeries(HeartRateSample.self, "heart_rate.csv", ["timestamp", "bpm", "context", "source"], folder) {
            [.instant($0.value.timestamp), .number($0.value.bpm, decimals: 0), .text($0.value.context.rawValue), source($0.sourceID)]
        }
        rows += try await writeSeries(HRVSample.self, "hrv.csv", ["timestamp", "value_ms", "metric", "context", "source"], folder) {
            [
                .instant($0.value.timestamp), .number($0.value.valueMs, decimals: 1), .text($0.value.metric.rawValue),
                .text($0.value.context.rawValue), source($0.sourceID)
            ]
        }
        rows += try await writeSeries(RRInterval.self, "rr_intervals.csv", ["timestamp", "ms", "source"], folder) {
            [.text(String(format: "%.3f", $0.value.timestamp.timeIntervalSince1970)), .number($0.value.ms, decimals: 1), source($0.sourceID)]
        }
        rows += try await writeSeries(RestingHeartRate.self, "resting_hr.csv", ["day", "timestamp", "bpm", "method", "source"], folder) {
            [
                .text($0.value.day.description), .instant($0.value.timestamp), .number($0.value.bpm, decimals: 1),
                .text($0.value.method.rawValue), source($0.sourceID)
            ]
        }
        rows += try await writeSeries(
            RespiratoryRateSample.self, "respiratory_rate.csv", ["timestamp", "breaths_per_min", "context", "source"], folder
        ) {
            [.instant($0.value.timestamp), .number($0.value.breathsPerMinute, decimals: 1), .text($0.value.context.rawValue), source($0.sourceID)]
        }
        rows += try await writeSeries(SpO2Sample.self, "spo2.csv", ["timestamp", "percent", "source"], folder) {
            [.instant($0.value.timestamp), .number($0.value.percent, decimals: 1), source($0.sourceID)]
        }
        rows += try await writeSeries(
            WristTemperatureSample.self, "wrist_temperature.csv", ["day", "timestamp", "celsius", "kind", "source"], folder
        ) {
            [
                .text($0.value.day.description), .instant($0.value.timestamp), .number($0.value.celsius, decimals: 2),
                .text($0.value.kind.rawValue), source($0.sourceID)
            ]
        }
        rows += try await writeSeries(VO2MaxSample.self, "vo2max.csv", ["timestamp", "ml_per_kg_min", "source"], folder) {
            [.instant($0.value.timestamp), .number($0.value.mlPerKgMin, decimals: 1), source($0.sourceID)]
        }
        rows += try await writeSeries(StepCountSample.self, "steps.csv", ["start", "end", "count", "source"], folder) {
            [.instant($0.value.start), .instant($0.value.end), .number($0.value.count, decimals: 0), source($0.sourceID)]
        }
        rows += try await writeSeries(ActiveEnergySample.self, "active_energy.csv", ["start", "end", "kcal", "source"], folder) {
            [.instant($0.value.start), .instant($0.value.end), .number($0.value.kilocalories, decimals: 1), source($0.sourceID)]
        }
        rows += try await writeSeries(BodyMassSample.self, "body_mass.csv", ["timestamp", "kg", "source"], folder) {
            [.instant($0.value.timestamp), .number($0.value.kilograms, decimals: 1), source($0.sourceID)]
        }
        return rows
    }

    /// Writes one sample table, 30 days at a time, so a long history never sits in memory at once.
    private func writeSeries<S: StorableSample>(
        _ type: S.Type,
        _ file: String,
        _ columns: [String],
        _ folder: URL,
        row: (Sourced<S>) -> [ExportValue]
    ) async throws -> Int {
        let url = folder.appendingPathComponent("samples").appendingPathComponent(file)
        try Data((columns.joined(separator: ",") + "\n").utf8).write(to: url)
        guard let range = try await services.samples.timeRange(type) else { return 0 }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var written = 0
        var from = range.lowerBound
        let end = range.upperBound.addingTimeInterval(1)
        while from < end {
            let to = min(end, from.addingTimeInterval(30 * 86_400))
            let chunk = try await services.samples.fetch(type, from: from, to: to)
            if !chunk.isEmpty {
                try handle.write(contentsOf: Data(ExportTable.csvLines(chunk.map(row)).utf8))
                written += chunk.count
            }
            from = to
        }
        return written
    }

    private func writeSleep(into folder: URL, sourceIndex: [UUID: Int]) async throws {
        var table = ExportTable(columns: ["session_start", "session_end", "is_nap", "stage_start", "stage_end", "stage", "source"])
        for session in try await services.sleep.sessions(endingFrom: .distantPast, to: .distantFuture) {
            for stage in session.value.stages {
                table.rows.append([
                    .instant(session.value.start), .instant(session.value.end), .integer(session.value.isNap ? 1 : 0),
                    .instant(stage.start), .instant(stage.end), .text(stage.stage.rawValue), .integer(sourceIndex[session.sourceID])
                ])
            }
        }
        try write(table.csv, to: "samples/sleep_stages.csv", in: folder)
    }

    private func writeWorkouts(into folder: URL, sourceIndex: [UUID: Int]) async throws {
        var workouts = ExportTable(columns: [
            "id", "start", "end", "type", "avg_hr", "max_hr", "kcal", "distance_m", "trimp", "strain", "muscular_load", "notes", "source"
        ])
        var sets = ExportTable(columns: [
            "workout_id", "exercise_id", "order", "set_type", "reps", "weight_kg", "duration_s", "distance_m", "rpe", "rir", "rest_s", "completed_at"
        ])
        for stored in try await services.workouts.workouts(startingFrom: .distantPast, to: .distantFuture) {
            let workout = stored.value
            workouts.rows.append([
                .text(workout.id.uuidString), .instant(workout.start), .instant(workout.end), .text(workout.type.rawValue),
                .number(workout.averageHeartRate, decimals: 0), .number(workout.maxHeartRate, decimals: 0),
                .number(workout.kilocalories, decimals: 0), .number(workout.distanceMeters, decimals: 0),
                .number(workout.trimp, decimals: 1), .number(workout.strain, decimals: 2), .number(workout.muscularLoad, decimals: 3),
                .text(workout.notes), .integer(sourceIndex[stored.sourceID])
            ])
            for set in try await services.workouts.sets(workoutID: workout.id) {
                sets.rows.append([
                    .text(set.workoutID.uuidString), .text(set.exerciseID), .integer(set.order), .text(set.setType.rawValue),
                    .integer(set.reps), .number(set.weightKg, decimals: 2), .number(set.durationSeconds, decimals: 0),
                    .number(set.distanceMeters, decimals: 0), .number(set.rpe, decimals: 1), .integer(set.rir),
                    .number(set.restSeconds, decimals: 0), .instant(set.completedAt)
                ])
            }
        }
        try write(workouts.csv, to: "samples/workouts.csv", in: folder)
        try write(sets.csv, to: "samples/strength_sets.csv", in: folder)

        var records = ExportTable(columns: ["exercise_id", "kind", "value", "at_weight_kg", "achieved_at"])
        records.rows = try await services.workouts.recentPersonalRecords(limit: Int(Int32.max)).map { record in
            [
                .text(record.exerciseID), .text(record.kind.rawValue), .number(record.value, decimals: 2),
                .number(record.atWeightKg, decimals: 2), .instant(record.achievedAt)
            ]
        }
        try write(records.csv, to: "personal_records.csv", in: folder)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(try await services.workouts.routines()).write(to: folder.appendingPathComponent("routines.json"))
    }

    // MARK: Files

    private func write(_ text: String, to path: String, in folder: URL) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(path))
    }

    static func relativeFiles(in folder: URL) -> [String] {
        let base = folder.standardizedFileURL.path + "/"
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(url.standardizedFileURL.path.replacingOccurrences(of: base, with: ""))
            }
        }
        return paths.sorted()
    }

    /// Zips a folder with the system's own archiver (a coordinated read "for uploading"), so no
    /// zip library is needed.
    static func zip(_ folder: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zipped, to: destination)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }
}
