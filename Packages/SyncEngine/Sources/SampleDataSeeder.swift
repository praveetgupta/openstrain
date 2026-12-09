import Adapters
import CoreModels
import Foundation
import Storage

/// Writes a generated sample data set into the database (demo mode, Simulator, tests).
public struct SampleDataSeeder: Sendable {
    public struct Summary: Hashable, Sendable {
        public let sourceID: UUID
        /// Rows written by this call. Seeding the same data again writes no new samples.
        public let samplesWritten: Int
        public let sleepSessions: Int
        public let workouts: Int
    }

    /// Settings key that marks the database as holding sample data ("1").
    public static let settingKey = "sample_data"

    private let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    @discardableResult
    public func seed(_ data: SampleDataSet, now: Date) async throws -> Summary {
        let source = try await SourceRepository(database)
            .resolve(origin: SampleDataSet.origin, profileID: "sample", priority: 0, now: now)
        let samples = SampleRepository(database)
        var written = 0
        written += try await samples.insert(data.heartRate, sourceID: source.id)
        written += try await samples.insert(data.hrv, sourceID: source.id)
        written += try await samples.insert(data.restingHeartRate, sourceID: source.id)
        written += try await samples.insert(data.respiratoryRate, sourceID: source.id)
        written += try await samples.insert(data.spo2, sourceID: source.id)
        written += try await samples.insert(data.wristTemperature, sourceID: source.id)
        written += try await samples.insert(data.vo2max, sourceID: source.id)
        written += try await samples.insert(data.steps, sourceID: source.id)
        written += try await samples.insert(data.activeEnergy, sourceID: source.id)
        written += try await samples.insert(data.bodyMass, sourceID: source.id)

        if let first = data.sleep.map(\.start).min(), let last = data.sleep.map(\.end).max() {
            try await SleepRepository(database).replaceSessions(overlapping: first...last, sourceID: source.id, with: data.sleep)
        }
        let workouts = WorkoutRepository(database)
        for workout in data.workouts {
            try await workouts.save(workout, sourceID: source.id, externalID: workout.id.uuidString)
        }
        try await ProfileRepository(database).setSetting(Self.settingKey, to: "1")
        return Summary(sourceID: source.id, samplesWritten: written, sleepSessions: data.sleep.count, workouts: data.workouts.count)
    }
}
