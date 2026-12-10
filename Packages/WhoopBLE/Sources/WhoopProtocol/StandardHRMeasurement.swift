public struct StandardHRMeasurement: Equatable, Sendable {
    public enum Contact: Equatable, Sendable {
        case unsupported, detected, absent
    }

    public let bpm: Int
    public let contact: Contact
    public let energyKilojoules: UInt16?
    public let rawRR: [UInt16]

    public init?(_ bytes: [UInt8]) {
        guard let flags = bytes.first, bytes.count >= 2 else { return nil }
        var index = 2
        if flags & 1 != 0 {
            guard let value = UInt16(wire: bytes, at: 1) else { return nil }
            bpm = Int(value)
            index += 1
        } else {
            bpm = Int(bytes[1])
        }
        contact = flags & 4 == 0 ? .unsupported : (flags & 2 == 0 ? .absent : .detected)
        if flags & 8 != 0 {
            guard let value = UInt16(wire: bytes, at: index) else { return nil }
            energyKilojoules = value
            index += 2
        } else {
            energyKilojoules = nil
        }
        let remaining = bytes.count - index
        if flags & 16 != 0 {
            guard remaining > 0, remaining.isMultiple(of: 2) else { return nil }
            rawRR = stride(from: index, to: bytes.count, by: 2).compactMap { UInt16(wire: bytes, at: $0) }
        } else {
            guard remaining == 0 else { return nil }
            rawRR = []
        }
    }
}

public enum RRUnitMode: CaseIterable, Sendable {
    case auto, sig1024Hz, milliseconds

    public func normalize(_ words: [UInt16], family: WhoopDeviceFamily) -> [Double] {
        let milliseconds = self == .milliseconds || (self == .auto && family == .whoop5)
        return words.map { Double($0) * (milliseconds ? 1 : 1_000 / 1_024) }
    }
}

/// Compares accumulations between notifications. Individual packet cadence has enough jitter
/// to obscure a 2.4% scale difference, so only sustained, contiguous evidence can override auto.
public struct RRUnitValidator: Sendable {
    public private(set) var resolved: RRUnitMode
    private let mode: RRUnitMode
    private var observedMs = 0.0
    private var rawSum = 0.0

    public init(mode: RRUnitMode = .auto, family: WhoopDeviceFamily) {
        self.mode = mode
        resolved = mode == .auto ? (family == .whoop5 ? .milliseconds : .sig1024Hz) : mode
    }

    public mutating func normalize(_ words: [UInt16], elapsed: Double?) -> [Double] {
        if mode == .auto { observe(words, elapsed: elapsed) }
        return resolved.normalize(words, family: .standard)
    }

    private mutating func observe(_ words: [UInt16], elapsed: Double?) {
        let sum = words.reduce(0.0) { $0 + Double($1) }
        guard let elapsed, (0.1...8).contains(elapsed), !words.isEmpty,
              words.allSatisfy({ (250...2_500).contains($0) }),
              abs(elapsed * 1_000 - sum) < 1_500 else {
            rawSum = 0
            observedMs = 0
            return
        }
        rawSum += sum
        observedMs += elapsed * 1_000
        guard rawSum >= 60_000 else { return }
        let msError = abs(observedMs - rawSum)
        let sigError = abs(observedMs - rawSum * 1_000 / 1_024)
        if min(msError, sigError) < rawSum * 0.01, abs(msError - sigError) > rawSum * 0.01 {
            resolved = msError < sigError ? .milliseconds : .sig1024Hz
        }
        rawSum = 0
        observedMs = 0
    }
}
