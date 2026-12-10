public struct BatteryMeasurement: Equatable, Sendable {
    public let percent: UInt8

    public init?(_ bytes: [UInt8]) {
        guard bytes.count == 1, let percent = bytes.first, percent <= 100 else { return nil }
        self.percent = percent
    }
}
