/// Every kind of data an adapter can deliver (spec §6).
public enum DataType: String, CaseIterable, Codable, Hashable, Sendable {
    case heartRate, hrv, rrIntervals, restingHR, respiratoryRate, spo2, wristTemperature,
         vo2max, steps, activeEnergy, sleep, workouts, bodyMass, menstrualFlow
}

/// How a heart-rate-variability value was computed. Apple Watch writes SDNN; WHOOP, Oura, Polar
/// and Garmin report RMSSD. The two are not comparable: never mix them in one baseline.
public enum HRVMetric: String, CaseIterable, Codable, Hashable, Sendable {
    case sdnn, rmssd
}

/// What the wearer was doing when a sample was taken, as far as the source tells us.
public enum SampleContext: String, CaseIterable, Codable, Hashable, Sendable {
    case rest, active, sleep, workout, unknown
}
