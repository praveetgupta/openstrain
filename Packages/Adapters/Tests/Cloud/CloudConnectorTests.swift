import Adapters
import CoreModels
import Foundation
import Testing

@Suite struct CloudConnectorTests {
    @Test func everyConnectorIsSwitchedOffAndRefusesEveryCall() async {
        #expect(CloudConnectors.all.count == 4)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for connector in CloudConnectors.all {
            #expect(!FeatureFlags.release.allows(connector.featureFlag), "\(connector.displayName)")
            #expect(await connector.isAvailable() == false)
            await #expect(throws: AdapterError.notEnabled) {
                try await connector.requestAuthorization(for: [.sleep])
            }
            await #expect(throws: AdapterError.notEnabled) {
                _ = try await connector.fetch(.sleep, since: nil, until: now)
            }
            await #expect(throws: AdapterError.notEnabled) {
                _ = try await connector.backfill(.heartRate, from: now.addingTimeInterval(-86_400), to: now)
            }
            await connector.disconnect()
        }
    }

    @Test func connectorsHaveDistinctIdentitiesAndFlags() {
        let connectors = CloudConnectors.all
        #expect(connectors.map(\.id) == [.googleHealth, .garmin, .zepp, .aggregator])
        #expect(connectors.map(\.featureFlag) == [.googleHealthAPI, .garminAPI, .zeppAPI, .aggregator])
        #expect(Set(connectors.map(\.displayName)).count == 4)
        #expect(connectors.allSatisfy { $0.capabilities.hrvMetric == .rmssd && !$0.capabilities.supportsBackgroundSync })
        #expect(connectors.allSatisfy { $0.capabilities.supported.contains(.sleep) })
    }
}

@Suite struct CloudMapperTests {
    private func sleeps(_ records: [NormalizedRecord]) -> [SleepSession] {
        records.compactMap { if case .sleep(let session) = $0.payload { session } else { nil } }
    }

    private func seconds(_ session: SleepSession, _ stage: SleepStage) -> TimeInterval {
        session.stages.filter { $0.stage == stage }.reduce(0) { $0 + $1.duration }
    }

    @Test func garminSummariesBecomeSleepRestingHeartRateStepsAndHRV() throws {
        let records = try GarminHealthMapper.records(from: Fixtures.data("cloud/garmin_health.json"))
        #expect(records.allSatisfy { $0.origin.kind == .garmin })
        #expect(Set(records.compactMap(\.externalID)).count == records.count)

        let sessions = sleeps(records)
        #expect(sessions.count == 2)
        let night = sessions[0]
        #expect(night.start == Date(timeIntervalSince1970: 1_796_148_000))
        #expect(night.end.timeIntervalSince(night.start) == 27_000)
        #expect(night.timeZoneID == TimeZone(secondsFromGMT: 19_800)?.identifier)
        #expect(seconds(night, .light) == 10_800)
        #expect(seconds(night, .deep) == 5400)
        #expect(seconds(night, .awake) == 1800)
        #expect(seconds(night, .rem) == 9000)
        #expect(night.stages.map(\.start) == night.stages.map(\.start).sorted())
        #expect(sessions[1].stages.map(\.stage) == [.asleepUnspecified], "no levels map: one unstaged block")

        let resting = records.compactMap { if case .restingHR(let value) = $0.payload { value } else { nil } }
        #expect(resting.map(\.bpm) == [52])
        #expect(resting.first?.day == LocalDay(year: 2026, month: 12, day: 2))
        #expect(resting.first?.method == .device)
        let steps = records.compactMap { if case .steps(let value) = $0.payload { value.count } else { nil } }
        #expect(steps == [8421])
        let hrv = records.compactMap { if case .hrv(let value) = $0.payload { value } else { nil } }
        #expect(hrv.map(\.valueMs) == [61])
        #expect(hrv.first?.metric == .rmssd && hrv.first?.context == .sleep)
        let breaths = records.compactMap { if case .respiratoryRate(let value) = $0.payload { value.breathsPerMinute } else { nil } }
        #expect(breaths == [14.2])
    }

    @Test func googleHealthResourcesUseTheUsersTimeZone() throws {
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let records = try GoogleHealthMapper.records(from: Fixtures.data("cloud/google_health.json"), timeZone: kolkata)
        #expect(records.allSatisfy { $0.origin.kind == .googleHealth })

        let sessions = sleeps(records)
        #expect(sessions.map(\.isNap) == [false, true])
        let night = sessions[0]
        #expect(night.timeZoneID == "Asia/Kolkata")
        #expect(night.end.timeIntervalSince(night.start) == 7.5 * 3600)
        #expect(LocalDay(date: night.start, timeZone: kolkata) == LocalDay(year: 2026, month: 12, day: 1))
        #expect(seconds(night, .awake) == 600)
        #expect(seconds(night, .light) == 15_000)
        #expect(seconds(night, .deep) == 5400)
        #expect(seconds(night, .rem) == 6000)
        #expect(night.stages.count == 5, "the unknown level is dropped")
        #expect(sessions[1].stages.map(\.stage) == [.asleepUnspecified])

        let utc = try #require(TimeZone(identifier: "UTC"))
        let inUTC = try GoogleHealthMapper.records(from: Fixtures.data("cloud/google_health.json"), timeZone: utc)
        #expect(sleeps(inUTC)[0].start.timeIntervalSince(night.start) == 19_800)

        let resting = records.compactMap { if case .restingHR(let value) = $0.payload { value.bpm } else { nil } }
        #expect(resting == [55])
        let hrv = records.compactMap { if case .hrv(let value) = $0.payload { value } else { nil } }
        #expect(hrv.map(\.valueMs) == [48.5])
        #expect(hrv.first?.metric == .rmssd)
    }

    @Test func aggregatorHypnogramBecomesStageIntervals() throws {
        let records = try AggregatorMapper.records(from: Fixtures.data("cloud/aggregator.json"))
        #expect(records.allSatisfy { $0.origin.kind == .aggregator && $0.origin.sourceName == "LUNA" })

        let sessions = sleeps(records)
        #expect(sessions.count == 2, "the entry with an unreadable date is skipped")
        let night = sessions[0]
        #expect(night.end.timeIntervalSince(night.start) == 7.5 * 3600)
        #expect(seconds(night, .light) == 5400 + 7800)
        #expect(seconds(night, .deep) == 5400)
        #expect(seconds(night, .awake) == 900)
        #expect(seconds(night, .rem) == 6300)
        #expect(night.stages.last?.end == night.end)
        #expect(sessions[1].isNap)
        #expect(sessions[1].stages.map(\.stage) == [.asleepUnspecified])

        let resting = records.compactMap { if case .restingHR(let value) = $0.payload { value.bpm } else { nil } }
        #expect(resting == [54])
        let hrv = records.compactMap { if case .hrv(let value) = $0.payload { value.valueMs } else { nil } }
        #expect(hrv == [42])
        let breaths = records.compactMap { if case .respiratoryRate(let value) = $0.payload { value.breathsPerMinute } else { nil } }
        #expect(breaths == [15.1])
    }

    @Test func malformedPayloadsThrowInsteadOfReturningHalfTheData() {
        let broken = Data(#"{"sleeps": [{"summaryId": 5}]}"#.utf8)
        #expect(throws: (any Error).self) { try GarminHealthMapper.records(from: broken) }
        #expect(throws: (any Error).self) { try AggregatorMapper.records(from: Data("{}".utf8)) }
        #expect((try? GarminHealthMapper.records(from: Data("{}".utf8)))?.isEmpty == true)
    }
}
