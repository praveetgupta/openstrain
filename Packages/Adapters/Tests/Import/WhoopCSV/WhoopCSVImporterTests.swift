import Adapters
import CoreModels
import Foundation
import Testing

/// The fixture files are synthetic: made-up numbers in the layout of a WHOOP export. No real
/// WHOOP data is in this repo.
@Suite struct WhoopCSVImporterTests {
    private func load(_ name: String) throws -> WhoopCSVImporter.Result {
        try WhoopCSVImporter.importFile(Fixtures.data("whoop_csv/\(name).csv"))
    }

    private let kolkata = TimeZone(secondsFromGMT: 19_800) ?? .current

    @Test func cyclesGiveRawPhysiologyAndKeepWhoopScoresApart() throws {
        let result = try load("physiological_cycles")
        #expect(result.kind == .cycles)
        #expect(result.skippedRows == 1, "the row without a cycle start is skipped")
        #expect(result.records.allSatisfy { $0.origin.kind == .whoopExport })
        #expect(Set(result.records.compactMap(\.externalID)).count == result.records.count)

        let resting = result.records.compactMap { if case .restingHR(let value) = $0.payload { value } else { nil } }
        #expect(resting.map(\.bpm) == [52, 58])
        #expect(resting.map(\.day) == [LocalDay(year: 2026, month: 12, day: 2), LocalDay(year: 2026, month: 12, day: 3)])
        let hrv = result.records.compactMap { if case .hrv(let value) = $0.payload { value } else { nil } }
        #expect(hrv.map(\.valueMs) == [71, 48])
        #expect(hrv.allSatisfy { $0.metric == .rmssd && $0.context == .sleep })
        let breaths = result.records.compactMap { if case .respiratoryRate(let value) = $0.payload { value.breathsPerMinute } else { nil } }
        #expect(breaths == [14.3, 15.0])
        let spo2 = result.records.compactMap { if case .spo2(let value) = $0.payload { value.percent } else { nil } }
        #expect(spo2 == [96.5, 95.8])
        let temperature = result.records.compactMap { if case .wristTemperature(let value) = $0.payload { value } else { nil } }
        #expect(temperature.map(\.celsius) == [33.4, 33.9])
        #expect(temperature.allSatisfy { $0.kind == .absolute })

        #expect(result.whoopDays.map(\.recoveryPercent) == [64, 31, nil])
        #expect(result.whoopDays.map(\.dayStrain) == [11.2, 15.6, 4.1])
        #expect(result.whoopDays.map(\.sleepPerformancePercent) == [88, 71, nil])
        #expect(result.whoopDays.last?.day == LocalDay(year: 2026, month: 12, day: 3), "no wake time: the cycle's start date")
        let noScores = result.records.contains { record in
            if case .workout = record.payload { return true }
            return false
        }
        #expect(!noScores)
    }

    @Test func sleepsCarryStageTotalsNapsAndTheRowsZone() throws {
        let result = try load("sleeps")
        #expect(result.kind == .sleeps)
        #expect(result.skippedRows == 1)
        #expect(result.whoopDays.isEmpty)
        let sessions = result.records.compactMap { if case .sleep(let session) = $0.payload { session } else { nil } }
        #expect(sessions.count == 3)
        #expect(sessions.map(\.isNap) == [false, true, false])

        let night = sessions[0]
        #expect(night.lightSeconds == 210 * 60)
        #expect(night.deepSeconds == 95 * 60)
        #expect(night.remSeconds == 110 * 60)
        #expect(night.awakeSeconds == 35 * 60)
        #expect(night.asleepSeconds == 415 * 60)
        #expect(night.end.timeIntervalSince(night.start) == 450 * 60)
        #expect(LocalDay(date: night.end, timeZone: kolkata) == LocalDay(year: 2026, month: 12, day: 2))
        #expect(night.stages.map(\.start) == night.stages.map(\.start).sorted())

        let unstaged = sessions[2]
        #expect(unstaged.stages.map(\.stage) == [.asleepUnspecified])
        #expect(unstaged.asleepSeconds == 372 * 60)
        #expect(unstaged.timeZoneID == TimeZone(secondsFromGMT: -18_000)?.identifier)
        #expect(unstaged.end.timeIntervalSince(unstaged.start) == 415 * 60)
    }

    @Test func workoutsMapTheActivityAndKeepWhoopStrainApart() throws {
        let result = try load("workouts")
        #expect(result.kind == .workouts)
        #expect(result.skippedRows == 1, "a workout that ends before it starts is skipped")
        let workouts = result.records.compactMap { if case .workout(let workout) = $0.payload { workout } else { nil } }
        #expect(workouts.map(\.type) == [.strength, .running, .other])
        #expect(workouts.map(\.notes) == ["Weightlifting", "Running", "Kite, land"])
        #expect(workouts[0].end.timeIntervalSince(workouts[0].start) == 65 * 60)
        #expect(workouts[0].averageHeartRate == 112 && workouts[0].maxHeartRate == 148 && workouts[0].kilocalories == 410)
        #expect(workouts.allSatisfy { $0.strain == nil && $0.trimp == nil && $0.muscularLoad == nil })
        #expect(result.whoopWorkoutStrain.count == 3)
        #expect(result.records.first.flatMap { $0.externalID.flatMap { result.whoopWorkoutStrain[$0] } } == 8.4)
    }

    @Test func headersAreMatchedByTheirWordsNotTheirPositionOrCase() throws {
        let text = """
        \u{FEFF}"WAKE ONSET","cycle TIMEZONE","Resting Heart Rate","HRV / heart rate variability (ms)","Cycle Start Time","Recovery Score"\r
        "2026-12-02 06:40:00","UTC+05:30","52","71","2026-12-01 23:10:00","64"\r
        """
        let result = try WhoopCSVImporter.importFile(text: text)
        #expect(result.kind == .cycles)
        #expect(result.records.count == 2)
        #expect(result.whoopDays.first?.recoveryPercent == 64)
    }

    @Test func filesThatAreNotAWhoopExportAreRejected() {
        #expect(throws: WhoopCSVImporter.ImportError.unknownFile) {
            try WhoopCSVImporter.importFile(text: "date,steps\n2026-12-01,8000\n")
        }
        #expect(throws: WhoopCSVImporter.ImportError.unreadable) { try WhoopCSVImporter.importFile(text: "") }
        #expect(throws: WhoopCSVImporter.ImportError.unreadable) {
            try WhoopCSVImporter.importFile(Data([0xFF, 0xFE, 0xFD]))
        }
    }

    @Test(arguments: [
        ("Weightlifting", WorkoutType.strength), ("Functional Fitness", .functionalStrength), ("Running", .running),
        ("Spin", .cycling), ("Stairmaster", .stairClimbing), ("Tennis", .racketSport), ("Cricket", .teamSport),
        ("Meditation", .other), ("", .other)
    ])
    func activityNamesMapToWorkoutTypes(name: String, expected: WorkoutType) throws {
        let text = "Workout start time,Workout end time,Cycle timezone,Activity name\n"
            + "2026-12-02 18:00:00,2026-12-02 19:00:00,UTC+05:30,\(name)\n"
        let result = try WhoopCSVImporter.importFile(text: text)
        let type = result.records.compactMap { if case .workout(let workout) = $0.payload { workout.type } else { nil } }
        #expect(type == [expected])
    }

    @Test func importingTheSameFileTwiceGivesTheSameIdentifiers() throws {
        let first = try load("physiological_cycles")
        let second = try load("physiological_cycles")
        #expect(first == second)
    }
}
