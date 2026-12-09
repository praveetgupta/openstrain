import CoreModels
import Foundation

/// Everything the sample generator produces, already in normalised form.
public struct SampleDataSet: Hashable, Sendable {
    public var heartRate: [HeartRateSample] = []
    public var hrv: [HRVSample] = []
    public var restingHeartRate: [RestingHeartRate] = []
    public var respiratoryRate: [RespiratoryRateSample] = []
    public var spo2: [SpO2Sample] = []
    public var wristTemperature: [WristTemperatureSample] = []
    public var vo2max: [VO2MaxSample] = []
    public var steps: [StepCountSample] = []
    public var activeEnergy: [ActiveEnergySample] = []
    public var bodyMass: [BodyMassSample] = []
    public var sleep: [SleepSession] = []
    public var workouts: [Workout] = []

    public init() {}

    /// Where sample records claim to come from.
    public static let origin = RecordOrigin(kind: .sample, sourceName: "Sample data", deviceModel: "Sample watch")

    /// Records of one data type, oldest first. Types the generator does not produce are empty.
    public func records(of type: DataType) -> [NormalizedRecord] {
        func wrap(_ payloads: [NormalizedRecord.Payload]) -> [NormalizedRecord] {
            payloads.map { NormalizedRecord(origin: Self.origin, payload: $0) }
        }
        switch type {
        case .heartRate: return wrap(heartRate.map { .heartRate($0) })
        case .hrv: return wrap(hrv.map { .hrv($0) })
        case .restingHR: return wrap(restingHeartRate.map { .restingHR($0) })
        case .respiratoryRate: return wrap(respiratoryRate.map { .respiratoryRate($0) })
        case .spo2: return wrap(spo2.map { .spo2($0) })
        case .wristTemperature: return wrap(wristTemperature.map { .wristTemperature($0) })
        case .vo2max: return wrap(vo2max.map { .vo2max($0) })
        case .steps: return wrap(steps.map { .steps($0) })
        case .activeEnergy: return wrap(activeEnergy.map { .activeEnergy($0) })
        case .bodyMass: return wrap(bodyMass.map { .bodyMass($0) })
        case .sleep: return wrap(sleep.map { .sleep($0) })
        case .workouts: return wrap(workouts.map { .workout($0) })
        case .rrIntervals, .menstrualFlow: return []
        }
    }
}

/// Serves generated data through the adapter interface: the Simulator, screenshots, tests and
/// the "Try with sample data" demo mode use it in place of a wearable.
public struct SampleDataAdapter: DeviceAdapter {
    public static let defaultDays = 120

    public let id = SourceKind.sample
    public let displayName = "Sample data"
    public let capabilities = AdapterCapabilities(
        supported: Set(DataType.allCases).subtracting([.rrIntervals, .menstrualFlow]),
        supportsBackgroundSync: false,
        supportsHistoricalBackfill: true,
        hrvMetric: .sdnn
    )
    public let dataSet: SampleDataSet

    /// Generates `days` days of data ending at `now`. The same arguments always give the same data.
    public init(days: Int = SampleDataAdapter.defaultDays, endingAt now: Date, timeZone: TimeZone, seed: UInt64 = 2026) {
        dataSet = SampleDataGenerator(days: days, now: now, timeZone: timeZone, seed: seed).generate()
    }

    public func isAvailable() async -> Bool { true }
    public func requestAuthorization(for types: Set<DataType>) async throws {}

    private static let delivered = SyncCursor(data: Data("sample-data-delivered".utf8))

    /// The data is fixed, so the first fetch returns everything and later fetches return nothing.
    public func fetch(_ type: DataType, since cursor: SyncCursor?, until: Date) async throws -> AdapterBatch {
        guard cursor == nil else { return AdapterBatch(records: [], cursor: Self.delivered) }
        return AdapterBatch(records: dataSet.records(of: type), cursor: Self.delivered)
    }

    public func backfill(_ type: DataType, from: Date, to: Date) async throws -> AdapterBatch {
        let records = dataSet.records(of: type).filter { record in
            let instant = Self.instant(of: record)
            return instant >= from && instant < to
        }
        // A backfill also hands out the cursor, so the sync after it fetches nothing new.
        return AdapterBatch(records: records, cursor: Self.delivered)
    }

    public func disconnect() async {}

    private static func instant(of record: NormalizedRecord) -> Date {
        switch record.payload {
        case .heartRate(let sample): sample.timestamp
        case .hrv(let sample): sample.timestamp
        case .rrIntervals(let beats): beats.first?.timestamp ?? .distantPast
        case .restingHR(let sample): sample.timestamp
        case .respiratoryRate(let sample): sample.timestamp
        case .spo2(let sample): sample.timestamp
        case .wristTemperature(let sample): sample.timestamp
        case .vo2max(let sample): sample.timestamp
        case .steps(let sample): sample.start
        case .activeEnergy(let sample): sample.start
        case .sleep(let session): session.end
        case .workout(let workout): workout.start
        case .bodyMass(let sample): sample.timestamp
        case .menstrualFlow: .distantPast
        }
    }
}
