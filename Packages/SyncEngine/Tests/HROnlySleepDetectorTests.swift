import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import Testing
@testable import SyncEngine

struct HROnlySleepDetectorTests {
    private let midnight = Date(timeIntervalSince1970: 1_780_272_000)

    private func samples(wakeEvidence: Bool = true) -> [HeartRateSample] {
        (-120..<550).flatMap { minute -> [HeartRateSample] in
            let sleeping = (-60..<420).contains(minute) || (!wakeEvidence && minute >= 420)
            return (0..<60).map { second in
                let elapsed = minute * 60 + second
                let bpm = (sleeping ? 52.0 : 72.0) + Double(second % 3)
                return HeartRateSample(timestamp: midnight.addingTimeInterval(Double(elapsed)), bpm: bpm)
            }
        }
    }

    @Test func estimatesOnsetAndWakeAsUnspecifiedSleep() throws {
        let nights = HROnlySleepDetector.sessions(
            heartRate: samples(), excluding: [], timeZone: .gmt, now: midnight.addingTimeInterval(40_000)
        )
        let night = try #require(nights.first)
        #expect(nights.count == 1)
        #expect(night.start == midnight.addingTimeInterval(-3_600))
        #expect(night.end == midnight.addingTimeInterval(25_200))
        #expect(night.asleepSeconds == 28_800)
        #expect(night.stages.map(\.stage) == [.asleepUnspecified])
    }

    @Test func requiresWakeEvidenceAndYieldsToExplicitSleep() {
        let now = midnight.addingTimeInterval(40_000)
        #expect(HROnlySleepDetector.sessions(heartRate: samples(wakeEvidence: false), excluding: [], timeZone: .gmt, now: now).isEmpty)
        let explicit = SleepSession(start: midnight, end: midnight.addingTimeInterval(20_000), timeZoneID: "GMT", stages: [])
        #expect(HROnlySleepDetector.sessions(heartRate: samples(), excluding: [explicit], timeZone: .gmt, now: now).isEmpty)
    }

    @Test func rejectsDisconnectedAndSparseOvernightData() {
        let now = midnight.addingTimeInterval(40_000)
        let history = samples()
        let sparse = stride(from: 0, to: history.count, by: 300).map { history[$0] }
        let outer = history.filter { abs($0.timestamp.timeIntervalSince(midnight.addingTimeInterval(10_000))) > 7_200 }
        #expect(HROnlySleepDetector.sessions(heartRate: sparse, excluding: [], timeZone: .gmt, now: now).isEmpty)
        #expect(HROnlySleepDetector.sessions(heartRate: outer, excluding: [], timeZone: .gmt, now: now).isEmpty)
    }

    @Test func scorerUsesStrapHeartRateAndBeatsOnAnInferredNight() async throws {
        let database = try AppDatabase.inMemory()
        let now = midnight.addingTimeInterval(40_000)
        let source = try await SourceRepository(database).resolve(
            origin: RecordOrigin(kind: .bluetoothHeartRate, deviceModel: "whoop5"), profileID: DeviceProfile.whoopBLE.id,
            priority: 0, now: now
        )
        var time = midnight
        let beats = (0..<24_000).map { index in
            let value = index.isMultiple(of: 2) ? 1_000.0 : 1_050.0
            time = time.addingTimeInterval(value / 1_000)
            return RRInterval(timestamp: time, ms: value)
        }
        try await SampleRepository(database).insertHeartRate(samples(), beats: beats, sourceID: source.id)
        let scorer = DailyScorer(database, config: try ScoringConfig.bundled(), timeZone: .gmt)
        let result = try await scorer.rescoreKeepingDays(now: now)
        let day = try #require(result.days.first)
        #expect(day.sourceID == source.id)
        #expect(day.mainSleep.asleepSeconds == 28_800)
        #expect(day.hrv?.metric == .rmssd)
        #expect(day.hrv?.valueMs == 50)
        #expect(day.restingHR?.bpm == 53)
        #expect(try await SleepRepository(database).sessions(endingFrom: .distantPast, to: now).isEmpty)
    }
}
