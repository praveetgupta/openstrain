import CoreModels
import Foundation
import Scoring
import Storage
import SyncEngine
import Testing
@testable import OpenStrain

@Suite struct WornDeviceAppTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    @Test func choosingTheWornDeviceDropsAnEarlierManualRecoverySource() async throws {
        let services = AppServices.inMemory()
        try await services.profile.setSetting(DailyScorer.primarySourceSettingKey, to: UUID().uuidString)
        #expect(await services.wornDevice() == nil)

        try await services.setWornDevice("whoop_hk", now: now)
        #expect(await services.wornDevice() == "whoop_hk")
        #expect(try await services.profile.setting(DailyScorer.primarySourceSettingKey) == nil)

        try await services.setWornDevice(nil, now: now)
        #expect(await services.wornDevice() == nil)
        #expect(AppServices.wearableChoices.map(\.profileID) == ["whoop_ble", "whoop_hk", "apple_watch"])
    }

    /// A night as WHOOP shares it through Apple Health: in bed, asleep without a stage, awake.
    private func unstagedNight() -> SleepSession {
        let start = now.addingTimeInterval(-9 * 3600)
        func stage(_ from: Double, _ to: Double, _ stage: SleepStage) -> SleepStageInterval {
            SleepStageInterval(start: start.addingTimeInterval(from * 60), end: start.addingTimeInterval(to * 60), stage: stage)
        }
        return SleepSession(start: start, end: start.addingTimeInterval(480 * 60), timeZoneID: "UTC", stages: [
            stage(0, 10, .awake), stage(10, 240, .asleepUnspecified), stage(240, 250, .awake), stage(250, 480, .asleepUnspecified)
        ])
    }

    @Test func aNightWithoutStagesIsShownAsAsleepAndNotAsLightSleep() {
        let night = unstagedNight()
        #expect(!SleepCopy.hasStages(night))
        #expect(SleepCopy.title(.asleepUnspecified, staged: false) == "Asleep")
        #expect(SleepCopy.title(.asleepUnspecified, staged: true) == "Light")
        #expect(night.asleepSeconds == 460 * 60)

        var staged = night
        staged.stages[1].stage = .deep
        #expect(SleepCopy.hasStages(staged))
    }

    @Test func theExportLeavesStageMinutesEmptyWhenTheDeviceSharesNone() async throws {
        let services = AppServices.inMemory()
        let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
        let source = try await services.sources.resolve(origin: band, profileID: "whoop_hk", priority: 0, now: now)
        try await services.sleep.save(unstagedNight(), sourceID: source.id)
        let day = try #require(try await services.dayScores(now: now).first)

        let row = Dictionary(uniqueKeysWithValues: zip(DailyExport.columns, DailyExport.row(for: day, checkIn: nil)))
        #expect(row["asleep_min"] == .number(460, decimals: 1))
        #expect(row["awake_min"] == .number(20, decimals: 1))
        #expect(row["light_min"] == .missing)
        #expect(row["deep_min"] == .missing)
        #expect(row["rem_min"] == .missing)
        #expect(row["source_profile"] == .text("whoop_hk"))
    }
}
