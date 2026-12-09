import CoreModels
import Foundation
import Storage
import Testing
@testable import OpenStrain

@Suite struct ExportTableTests {
    @Test func valuesRenderTheSameEverywhere() {
        #expect(ExportValue.number(7.26, decimals: 1).csv == "7.3")
        #expect(ExportValue.number(1234.5, decimals: 2).csv == "1234.50")
        #expect(ExportValue.number(nil, decimals: 2) == .missing)
        #expect(ExportValue.number(.nan, decimals: 2) == .missing)
        #expect(ExportValue.integer(nil).csv.isEmpty)
        #expect(ExportValue.missing.json == "null")
        #expect(ExportValue.text("plain").csv == "plain")
        #expect(ExportValue.text("a, \"b\"").csv == "\"a, \"\"b\"\"\"")
        #expect(ExportValue.text("two\nlines").csv == "\"two\nlines\"")
        #expect(ExportValue.text("say \"hi\"").json == "\"say \\\"hi\\\"\"")
    }

    @Test func instantsAreISO8601InUTCOrWithTheLocalOffset() {
        let date = Date(timeIntervalSince1970: 1_796_605_200)
        #expect(ExportValue.instant(date) == .text("2026-12-07T01:00:00Z"))
        #expect(ExportValue.localInstant(date, timeZoneID: "Asia/Kolkata") == .text("2026-12-07T06:30:00+05:30"))
        #expect(ExportValue.instant(nil) == .missing)
    }

    @Test func aTableIsTheSameDataAsCSVAndJSON() throws {
        var table = ExportTable(columns: ["date", "recovery", "note"])
        table.rows = [[.text("2026-12-07"), .integer(64), .missing], [.text("2026-12-08"), .missing, .text("a,b")]]
        #expect(table.csv == "date,recovery,note\n2026-12-07,64,\n2026-12-08,,\"a,b\"\n")
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(table.json.utf8)) as? [[String: Any]])
        #expect(parsed.count == 2)
        #expect(parsed[0]["recovery"] as? Int == 64)
        #expect(parsed[0]["note"] is NSNull)
        #expect(parsed[1]["note"] as? String == "a,b")
    }
}

@Suite struct DataExportTests {
    private static let now = Date(timeIntervalSince1970: 1_796_644_800)
    private static let zone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("export-test-\(UUID().uuidString)", isDirectory: true)
    }

    private func lines(_ path: String, in summary: DataExporter.Summary) throws -> [String] {
        let text = try String(contentsOf: summary.folder.appendingPathComponent(path), encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    private func seeded(days: Int) async throws -> AppServices {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: days, now: Self.now, timeZone: Self.zone)
        try await services.rescore(now: Self.now)
        return services
    }

    @Test func theDailyColumnsAreTheDocumentedSchema() {
        #expect(DailyExport.columns == [
            "date", "source_profile", "recovery", "recovery_mode", "recovery_confidence", "day_strain", "sleep_performance",
            "sleep_need_min", "hrv_ms", "hrv_metric", "rhr", "resp_rate", "spo2", "temp_delta", "asleep_min", "light_min",
            "deep_min", "rem_min", "awake_min", "sleep_onset", "wake_onset", "readiness_1_5", "soreness_1_5", "muscular_load",
            "algo_version"
        ])
        let readme = ExportReadme.text(appVersion: "1.0.0 (1)", algoVersion: "0.6.0", exportedAt: Self.now)
        for column in DailyExport.columns {
            #expect(readme.contains(column), "README does not describe \(column)")
        }
    }

    @Test func everyDatabaseTableIsExportedOrLeftOutForAStatedReason() async throws {
        let services = AppServices.inMemory()
        let tables = Set(try await services.database.tableNames())
        let known = Set(DataExporter.tablesExported.keys).union(DataExporter.tablesNotExported.keys)
        #expect(tables.subtracting(known).isEmpty, "tables missing from the export lists: \(tables.subtracting(known).sorted())")
        #expect(known.subtracting(tables).isEmpty, "export lists name tables that do not exist: \(known.subtracting(tables).sorted())")
        #expect(Set(DataExporter.tablesExported.keys).isDisjoint(with: DataExporter.tablesNotExported.keys))
    }

    @Test func aFullExportHoldsEveryStoredRow() async throws {
        let services = try await seeded(days: 30)
        // A morning check-in on the newest day and a behaviour answer.
        let latest = try #require(try await services.daily.latestSummary())
        try await services.journal.save(JournalDefaults.readiness)
        try await services.journal.save(JournalDefaults.soreness)
        try await services.journal.save([
            JournalEntry(cycleID: latest.cycle.id, questionID: JournalDefaults.readiness.id, value: 4),
            JournalEntry(cycleID: latest.cycle.id, questionID: JournalDefaults.soreness.id, value: 2)
        ])
        let whoop = ImportedDayScore(day: latest.cycle.wakeDay, source: .whoopExport, recovery: 64, dayStrain: 11.2, sleepPerformance: 0.88)
        try await services.daily.save([whoop])

        let parent = folder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let summary = try await DataExporter(services: services).export(now: Self.now, into: parent, timeZone: Self.zone)

        #expect(summary.folder.lastPathComponent == "OpenStrain-export-2026-12-07")
        #expect(Set(summary.files) == Set(DataExporter.tablesExported.values).union(["daily_metrics.json", "README.txt"]))
        #expect(summary.days == 30)

        // Daily metrics: one row per scored day, CSV and JSON agree, values match what is stored.
        let daily = try lines("daily_metrics.csv", in: summary)
        #expect(daily.first == DailyExport.columns.joined(separator: ","))
        #expect(daily.count == 31)
        let jsonData = try Data(contentsOf: summary.folder.appendingPathComponent("daily_metrics.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]])
        #expect(json.count == 30)
        let last = try #require(json.last)
        #expect(Set(last.keys) == Set(DailyExport.columns))
        #expect(last["date"] as? String == latest.cycle.wakeDay.description)
        #expect(last["recovery"] as? Int == latest.metrics.recovery)
        #expect(last["recovery_mode"] as? String == "full")
        #expect(["high", "medium", "low"].contains(last["recovery_confidence"] as? String ?? ""))
        #expect(last["source_profile"] as? String == "sample")
        #expect(last["hrv_metric"] as? String == "sdnn")
        #expect(last["readiness_1_5"] as? Int == 4)
        #expect(last["soreness_1_5"] as? Int == 2)
        #expect(last["algo_version"] as? String == latest.metrics.algoVersion)
        let performance = try #require(last["sleep_performance"] as? Double)
        #expect(abs(performance - (latest.metrics.sleepPerformance ?? 0) * 100) < 0.06)
        let asleep = try #require(last["asleep_min"] as? Double)
        #expect(abs(asleep - (latest.metrics.sleepActualSeconds ?? 0) / 60) < 0.06)
        #expect((last["wake_onset"] as? String)?.hasSuffix("+05:30") == true)
        #expect(json.first?["recovery"] is NSNull)
        #expect(daily.last?.split(separator: ",", omittingEmptySubsequences: false).count == DailyExport.columns.count)

        // Raw samples: header plus one line per stored row.
        #expect(try lines("samples/heart_rate.csv", in: summary).count == 1 + (try await services.samples.count(HeartRateSample.self)))
        #expect(try lines("samples/hrv.csv", in: summary).count == 1 + (try await services.samples.count(HRVSample.self)))
        #expect(try lines("samples/steps.csv", in: summary).count == 1 + (try await services.samples.count(StepCountSample.self)))
        #expect(try lines("samples/resting_hr.csv", in: summary).count == 1 + 30)
        #expect(try lines("samples/sleep_stages.csv", in: summary).count == 1 + (try await services.database.rowCount(in: "sleep_stage")))
        #expect(try lines("samples/workouts.csv", in: summary).count == 1 + (try await services.database.rowCount(in: "workout")))
        #expect(try lines("samples/rr_intervals.csv", in: summary) == ["timestamp,ms,source"])
        #expect(summary.sampleRows > 15_000)
        let firstHeartRate = try lines("samples/heart_rate.csv", in: summary)[1].split(separator: ",", omittingEmptySubsequences: false)
        #expect(firstHeartRate.count == 4)
        #expect(firstHeartRate.last == "1")

        #expect(try lines("journal.csv", in: summary).count == 3)
        #expect(try lines("imported_scores.csv", in: summary).last == "\(latest.cycle.wakeDay.description),whoop_export,64,11.2,88")
        #expect(try lines("sources.csv", in: summary).last?.hasPrefix("1,Sample data,sample,sample,") == true)
        #expect(try lines("README.txt", in: summary).first == "OpenStrain data export")

        // The zip is a real zip next to the folder.
        let archive = try #require(summary.archive)
        #expect(archive.lastPathComponent == "OpenStrain-export-2026-12-07.zip")
        #expect(try Data(contentsOf: archive).prefix(2) == Data("PK".utf8))
    }

    @Test func anEmptyDatabaseExportsHeadersOnly() async throws {
        let parent = folder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let summary = try await DataExporter(services: AppServices.inMemory()).export(now: Self.now, into: parent, timeZone: Self.zone)
        #expect(summary.days == 0)
        #expect(summary.sampleRows == 0)
        #expect(try lines("daily_metrics.csv", in: summary) == [DailyExport.columns.joined(separator: ",")])
        #expect(try lines("samples/heart_rate.csv", in: summary) == ["timestamp,bpm,context,source"])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: summary.folder.appendingPathComponent("daily_metrics.json")))
        #expect((json as? [Any])?.isEmpty == true)
    }

    @Test func aNewExportReplacesTheOldOneInTheWorkingFolder() async throws {
        let services = try await seeded(days: 5)
        let first = try await DataExporter(services: services).export(now: Self.now.addingTimeInterval(-86_400), timeZone: Self.zone)
        let second = try await DataExporter(services: services).export(now: Self.now, timeZone: Self.zone)
        #expect(!FileManager.default.fileExists(atPath: first.folder.path))
        #expect(FileManager.default.fileExists(atPath: second.folder.path))
        DataExporter.removeOldExports()
        #expect(!FileManager.default.fileExists(atPath: second.folder.path))
    }
}
