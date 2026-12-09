import CoreModels
import Foundation
import Testing

@Suite struct SleepSessionTests {
    private let bedtime = Date(timeIntervalSince1970: 1_796_670_000)

    private func minutes(_ value: Double) -> Date { bedtime.addingTimeInterval(value * 60) }

    private func interval(_ from: Double, _ to: Double, _ stage: SleepStage) -> SleepStageInterval {
        SleepStageInterval(start: minutes(from), end: minutes(to), stage: stage)
    }

    /// In bed 0–480 min. Awake 0–15, light 15–135, deep 135–195, awake 195–205, rem 205–295, light 295–480.
    private var night: SleepSession {
        SleepSession(
            start: minutes(0),
            end: minutes(480),
            timeZoneID: "Asia/Kolkata",
            stages: [
                interval(0, 480, .inBed),
                interval(0, 15, .awake),
                interval(15, 135, .light),
                interval(135, 195, .deep),
                interval(195, 205, .awake),
                interval(205, 295, .rem),
                interval(295, 480, .light)
            ]
        )
    }

    @Test func stageTotals() {
        #expect(night.lightSeconds == (120 + 185) * 60)
        #expect(night.deepSeconds == 60 * 60)
        #expect(night.remSeconds == 90 * 60)
        #expect(night.awakeSeconds == 25 * 60)
        #expect(night.asleepSeconds == 455 * 60)
    }

    @Test func inBedCountsOverlappingIntervalsOnce() {
        #expect(night.inBedSeconds == 480 * 60)
    }

    @Test func inBedWithoutAnInBedIntervalIsTheUnionOfStages() {
        var session = night
        session.stages.removeAll { $0.stage == .inBed }
        #expect(session.inBedSeconds == 480 * 60)
    }

    @Test func inBedSkipsGapsBetweenIntervals() {
        let session = SleepSession(
            start: minutes(0),
            end: minutes(120),
            timeZoneID: "UTC",
            stages: [interval(0, 30, .light), interval(60, 120, .deep)]
        )
        #expect(session.inBedSeconds == 90 * 60)
    }

    @Test func latencyAndEfficiency() throws {
        #expect(night.latencySeconds == TimeInterval(900))
        let efficiency = try #require(night.efficiency)
        #expect(abs(efficiency - 455.0 / 480.0) < 1e-9)
    }

    @Test func sessionWithoutStagesFallsBackToItsSpan() {
        let session = SleepSession(start: minutes(0), end: minutes(60), timeZoneID: "UTC", stages: [])
        #expect(session.inBedSeconds == 3600)
        #expect(session.asleepSeconds == 0)
        #expect(session.latencySeconds == nil)
        #expect(session.efficiency == 0)
    }

    @Test func neverAsleepHasNoLatency() {
        let session = SleepSession(start: minutes(0), end: minutes(60), timeZoneID: "UTC", stages: [interval(0, 60, .awake)])
        #expect(session.latencySeconds == nil)
        #expect(session.efficiency == 0)
    }

    @Test func zeroLengthSessionHasNoEfficiency() {
        let session = SleepSession(start: minutes(0), end: minutes(0), timeZoneID: "UTC", stages: [])
        #expect(session.efficiency == nil)
    }

    @Test func onlyAsleepStagesCountAsAsleep() {
        #expect(SleepStage.allCases.filter(\.isAsleep) == [.light, .deep, .rem, .asleepUnspecified])
    }
}
