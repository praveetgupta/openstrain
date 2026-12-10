import Foundation

public struct WhoopHistoryRecord: Equatable, Sendable {
    public let timestamp: Date
    public let bpm: UInt8
    public let rrMilliseconds: [Double]
}

public enum WhoopHistoryDecoder {
    public static func decode(_ frame: WhoopFrame, family: WhoopDeviceFamily) -> WhoopHistoryRecord? {
        guard frame.packetType == 0x2F else { return nil }
        let bytes = frame.inner
        let gen5 = family == .whoop5
        switch family {
        case .whoop5:
            guard bytes.count == 112, frame.sequence == 18 else { return nil }
        case .whoop4:
            guard bytes.count == 96, frame.sequence == 24 else { return nil }
        case .standard: return nil
        }
        let hr = gen5 ? 14 : 17
        let count = Int(bytes[hr + 1])
        guard bytes[hr] > 0, count <= 4,
              let seconds = UInt32(wire: bytes, at: 7), seconds >= 946_684_800,
              let fraction = UInt16(wire: bytes, at: 11), fraction < 32_768 else { return nil }
        let rr = (0..<count).compactMap { UInt16(wire: bytes, at: hr + 2 + $0 * 2) }
        let normalized = (gen5 ? RRUnitMode.sig1024Hz : .milliseconds).normalize(rr, family: family)
        return WhoopHistoryRecord(
            timestamp: Date(timeIntervalSince1970: Double(seconds) + Double(fraction) / 32_768),
            bpm: bytes[hr],
            rrMilliseconds: normalized
        )
    }
}
