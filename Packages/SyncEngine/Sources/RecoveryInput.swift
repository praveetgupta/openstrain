import Adapters
import CoreModels
import Foundation
import Storage

struct RecoveryInput {
    let source: DataSource?
    let nights: [SleepSession]

    static func load(
        database: AppDatabase, registry: DeviceProfileRegistry, timeZone: TimeZone, now: Date
    ) async throws -> RecoveryInput {
        let sources = try await SourceRepository(database).all()
        let settings = ProfileRepository(database)
        let chosen = try await settings.setting(DailyScorer.primarySourceSettingKey)
        let worn = try await settings.setting(DailyScorer.wornDeviceSettingKey)
        let end = now.addingTimeInterval(1)
        let sessions = try await SleepRepository(database).sessions(endingFrom: .distantPast, to: end)
        let bySource = Dictionary(grouping: sessions, by: \.sourceID)
        let explicit = sessions.map(\.value)
        func input(_ source: DataSource) async throws -> RecoveryInput {
            let own = bySource[source.id, default: []].map(\.value)
            guard source.kind == .bluetoothHeartRate, source.profileID == DeviceProfile.whoopBLE.id,
                  source.origin.deviceModel == "whoop5" else { return RecoveryInput(source: source, nights: own) }
            let samples = try await SampleRepository(database).fetch(HeartRateSample.self, from: .distantPast, to: end, sourceID: source.id)
            let inferred = HROnlySleepDetector.sessions(heartRate: samples.map(\.value), excluding: explicit, timeZone: timeZone, now: now)
            return RecoveryInput(source: source, nights: explicit + inferred)
        }
        if let source = sources.first(where: { $0.id.uuidString == chosen }) {
            return try await input(source)
        }
        var ordered = sources.filter { source in
            source.profileID.flatMap(registry.profile(id:))?.canBePrimaryRecoverySource ?? true
        }
        if let worn {
            ordered = ordered.filter { $0.profileID == worn } + ordered.filter { $0.profileID != worn }
        }
        for source in ordered {
            let result = try await input(source)
            if !result.nights.isEmpty { return result }
        }
        return RecoveryInput(source: nil, nights: [])
    }
}
