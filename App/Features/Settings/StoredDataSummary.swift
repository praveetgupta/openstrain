import CoreModels
import Foundation
import Storage

/// Row counts shown in Settings, so it is visible what the database holds.
struct StoredDataSummary: Equatable, Sendable {
    let nights: Int
    let workouts: Int
    let heartRateSamples: Int
    let isSampleData: Bool

    static func load(from services: AppServices) async -> StoredDataSummary? {
        do {
            return StoredDataSummary(
                nights: try await services.database.rowCount(in: "sleep_session"),
                workouts: try await services.database.rowCount(in: "workout"),
                heartRateSamples: try await services.samples.count(HeartRateSample.self),
                isSampleData: await services.hasSampleData()
            )
        } catch {
            return nil
        }
    }
}
