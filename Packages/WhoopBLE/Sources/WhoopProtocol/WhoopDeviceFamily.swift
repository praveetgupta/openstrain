public enum WhoopDeviceFamily: String, CaseIterable, Sendable {
    case whoop5, whoop4, standard

    public var label: String {
        switch self {
        case .whoop5: "WHOOP 5.0 / Peak / MG"
        case .whoop4: "WHOOP 4.0"
        case .standard: "Standard BLE HR Strap"
        }
    }

    public var service: String? { uuid(1) }
    public var commandWrite: String? { uuid(2) }
    public var notifications: [String] {
        (self == .whoop5 ? [3, 4, 5, 7] : [3, 4, 5]).compactMap(uuid(_:))
    }

    public var accessoryServiceUUIDs: [String] {
        service.map { [$0, "180D"] } ?? ["180D"]
    }

    private func uuid(_ member: Int) -> String? {
        switch self {
        case .whoop5: "FD4B000\(member)-CCE1-4033-93CE-002D5875F58A"
        case .whoop4: "6108000\(member)-8D6D-82B8-614A-1C8CB0F8DCC6"
        case .standard: nil
        }
    }
}

extension FixedWidthInteger {
    var wireBytes: [UInt8] {
        (0..<(Self.bitWidth / 8)).map { UInt8(truncatingIfNeeded: self >> ($0 * 8)) }
    }

    init?(wire bytes: [UInt8], at index: Int) {
        let width = Self.bitWidth / 8
        guard index >= 0, index <= bytes.count - width else { return nil }
        self = (0..<width).reduce(0) { $0 | (Self(bytes[index + $1]) << ($1 * 8)) }
    }
}
