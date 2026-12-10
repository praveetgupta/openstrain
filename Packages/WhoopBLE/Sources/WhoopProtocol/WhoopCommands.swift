public enum HapticPulses: UInt8, CaseIterable, Sendable {
    case single = 1, double, triple
}

public enum WhoopCommand: Equatable, Sendable {
    case hello, version, battery, dataRange, sendHistoricalData
    case haptic(HapticPulses)
    case setAlarm(unixSeconds: UInt32)
    case disableAlarm
    case toggleHRBroadcast(Bool)

    public func opcode(for family: WhoopDeviceFamily) -> UInt8? {
        guard family != .standard else { return nil }
        switch self {
        case .hello: return family == .whoop5 ? 0x91 : 0x23
        case .version: return family == .whoop5 ? 0x91 : 0x07
        case .battery: return 0x1A
        case .dataRange: return 0x22
        case .sendHistoricalData: return 0x16
        case .haptic: return family == .whoop5 ? 0x13 : 0x4F
        case .setAlarm: return 0x42
        case .disableAlarm: return 0x45
        case .toggleHRBroadcast: return 0x0E
        }
    }

    public func encode(for family: WhoopDeviceFamily, sequence: UInt8) -> [UInt8]? {
        guard let opcode = opcode(for: family), Self.isAllowed(opcode: opcode, family: family) else { return nil }
        return WhoopFrame(inner: [0x23, sequence, opcode] + body(for: family))?.encoded(for: family)
    }

    public static func isAllowed(opcode: UInt8, family: WhoopDeviceFamily) -> Bool {
        let allowed: [Self] = [.hello, .version, .battery, .dataRange, .sendHistoricalData, .haptic(.single),
                               .setAlarm(unixSeconds: 0), .disableAlarm, .toggleHRBroadcast(true)]
        return allowed.contains { $0.opcode(for: family) == opcode }
    }

    private static let waveform: [UInt8] = [47, 152] + Array(repeating: 0, count: 6)

    private func body(for family: WhoopDeviceFamily) -> [UInt8] {
        switch self {
        case .hello, .version:
            return [family == .whoop5 ? 1 : 0]
        case .battery, .dataRange, .sendHistoricalData:
            return [0]
        case .toggleHRBroadcast(let enabled):
            return [enabled ? 1 : 0]
        case .haptic(let pulses):
            return family == .whoop5
                ? [1] + Self.waveform + [0, 0, pulses.rawValue - 1]
                : [2, pulses.rawValue, 0, 0, 0]
        case .setAlarm(let seconds):
            if family == .whoop5 {
                return [4, 1] + seconds.wireBytes + [0, 0] + Self.waveform + [0, 0, 7, 30, 0]
            }
            return [1] + seconds.wireBytes + [0, 0, 0, 0]
        case .disableAlarm:
            return family == .whoop5 ? [2, 1] : [1]
        }
    }
}

public struct WhoopCommandResponse: Sendable {
    public let opcode: UInt8
    public let requestSequence: UInt8
    public let result: UInt8
    private let payload: [UInt8]

    public var succeeded: Bool { result == 1 }
    public var pending: Bool { result == 2 }

    public init?(_ frame: WhoopFrame) {
        guard frame.packetType == 0x24, frame.inner.count >= 5 else { return nil }
        opcode = frame.opcode
        requestSequence = frame.inner[3]
        result = frame.inner[4]
        payload = Array(frame.inner.dropFirst(5))
    }

    public func battery(for family: WhoopDeviceFamily) -> Double? {
        guard succeeded, opcode == WhoopCommand.battery.opcode(for: family) else { return nil }
        let percent = family == .whoop5
            ? payload.first.map(Double.init)
            : UInt16(wire: payload, at: 0).map { Double($0) / 10 }
        return percent.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    public func firmware(for family: WhoopDeviceFamily) -> String? {
        guard succeeded, opcode == WhoopCommand.version.opcode(for: family) else { return nil }
        let components: [UInt32]
        if family == .whoop5 {
            guard payload.count >= 98, payload[91] == 50, let suffix = UInt32(wire: payload, at: 94) else { return nil }
            components = payload[91...93].map(UInt32.init) + [suffix]
        } else {
            components = [1, 5, 9, 13].compactMap { UInt32(wire: payload, at: $0) }
        }
        guard components.count == 4, components[0] > 0 else { return nil }
        return components.map(String.init).joined(separator: ".")
    }
}
