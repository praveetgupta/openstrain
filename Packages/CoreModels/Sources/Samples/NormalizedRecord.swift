/// One piece of data from an adapter: where it came from, plus the value in SI units and UTC.
///
/// Every `DataType` has exactly one payload case. Adapters return these; the sync engine
/// de-duplicates and stores them.
public struct NormalizedRecord: Hashable, Sendable {
    public enum Payload: Hashable, Sendable {
        case heartRate(HeartRateSample)
        case hrv(HRVSample)
        /// One series of consecutive beat-to-beat intervals.
        case rrIntervals([RRInterval])
        case restingHR(RestingHeartRate)
        case respiratoryRate(RespiratoryRateSample)
        case spo2(SpO2Sample)
        case wristTemperature(WristTemperatureSample)
        case vo2max(VO2MaxSample)
        case steps(StepCountSample)
        case activeEnergy(ActiveEnergySample)
        case sleep(SleepSession)
        case workout(Workout)
        case bodyMass(BodyMassSample)
        case menstrualFlow(MenstrualFlowSample)
    }

    public var origin: RecordOrigin
    /// Stable identifier of the record at its source (for Apple Health, the sample UUID). Used
    /// to drop records already stored and to apply deletions.
    public var externalID: String?
    public var payload: Payload

    public init(origin: RecordOrigin, externalID: String? = nil, payload: Payload) {
        self.origin = origin
        self.externalID = externalID
        self.payload = payload
    }

    public var dataType: DataType {
        switch payload {
        case .heartRate: .heartRate
        case .hrv: .hrv
        case .rrIntervals: .rrIntervals
        case .restingHR: .restingHR
        case .respiratoryRate: .respiratoryRate
        case .spo2: .spo2
        case .wristTemperature: .wristTemperature
        case .vo2max: .vo2max
        case .steps: .steps
        case .activeEnergy: .activeEnergy
        case .sleep: .sleep
        case .workout: .workouts
        case .bodyMass: .bodyMass
        case .menstrualFlow: .menstrualFlow
        }
    }
}
