import CoreModels
import Foundation
@testable import Storage

/// Fixed instants and a ready-made source for the storage tests.
enum Fixture {
    /// 2026-12-07 00:00:00 UTC.
    static let midnight = Date(timeIntervalSince1970: 1_796_601_600)
    static let day = LocalDay(year: 2026, month: 12, day: 7)

    static func at(_ minutes: Double) -> Date { midnight.addingTimeInterval(minutes * 60) }

    static let watch = RecordOrigin(
        kind: .healthkit,
        sourceName: "Asha's Apple Watch",
        bundleIdentifier: "com.example.watch",
        productType: "Watch7,5",
        deviceManufacturer: "Apple Inc.",
        deviceModel: "Watch"
    )
    static let band = RecordOrigin(kind: .healthkit, sourceName: "WHOOP", bundleIdentifier: "com.example.band")
    static let manual = RecordOrigin(kind: .manual)

    static func source(
        _ origin: RecordOrigin,
        in database: AppDatabase,
        profile: String? = nil,
        priority: Int = 0
    ) async throws -> DataSource {
        try await SourceRepository(database).resolve(origin: origin, profileID: profile, priority: priority, now: midnight)
    }
}
