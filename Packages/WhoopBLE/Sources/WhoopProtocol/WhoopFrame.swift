public struct WhoopFrame: Equatable, Sendable {
    public let inner: [UInt8]

    public var packetType: UInt8 { inner[0] }
    public var sequence: UInt8 { inner[1] }
    public var opcode: UInt8 { inner[2] }
    public var body: [UInt8] { Array(inner.dropFirst(3)) }

    public init?(inner: [UInt8]) {
        guard inner.count >= 3, inner.count <= Self.maximumDeclaredLength - 4 else { return nil }
        self.inner = inner
    }

    private static let maximumDeclaredLength = 8_192

    public func encoded(for family: WhoopDeviceFamily) -> [UInt8]? {
        guard family != .standard else { return nil }
        if packetType == 0x23, !WhoopCommand.isAllowed(opcode: opcode, family: family) { return nil }
        var payload = inner
        if family == .whoop5 {
            payload += Array(repeating: 0, count: (4 - payload.count % 4) % 4)
        }
        let length = UInt16(payload.count + 4).wireBytes
        var header: [UInt8]
        if family == .whoop5 {
            header = [0xAA, 1] + length + [0, 1]
            header += WhoopCRC.modbus(header).wireBytes
        } else {
            header = [0xAA] + length + [WhoopCRC.crc8(length)]
        }
        return header + payload + WhoopCRC.crc32(payload).wireBytes
    }

    public static func decode(_ bytes: [UInt8], family: WhoopDeviceFamily) -> Self? {
        guard let length = frameLength(bytes, family: family), bytes.count == length else { return nil }
        let footer = length - 4
        let inner = bytes[headerSize(family)..<footer]
        guard WhoopCRC.crc32(inner) == UInt32(wire: bytes, at: footer) else { return nil }
        return Self(inner: Array(inner))
    }

    fileprivate static func headerSize(_ family: WhoopDeviceFamily) -> Int {
        family == .whoop5 ? 8 : 4
    }

    fileprivate static func frameLength(_ bytes: [UInt8], family: WhoopDeviceFamily) -> Int? {
        let count = headerSize(family)
        guard family != .standard, bytes.count >= count, bytes[0] == 0xAA else { return nil }
        let index = family == .whoop5 ? 2 : 1
        guard let raw = UInt16(wire: bytes, at: index), (7...maximumDeclaredLength).contains(Int(raw)) else { return nil }
        if family == .whoop5 {
            guard bytes[1] == 1, WhoopCRC.modbus(bytes.prefix(6)) == UInt16(wire: bytes, at: 6) else { return nil }
        } else {
            guard WhoopCRC.crc8(bytes[1...2]) == bytes[3] else { return nil }
        }
        return count + Int(raw)
    }
}

public struct WhoopFrameBuffer: Sendable {
    private let family: WhoopDeviceFamily
    private var buffer: [UInt8] = []

    public init(family: WhoopDeviceFamily) {
        self.family = family
    }

    public mutating func append(_ chunk: [UInt8]) -> [WhoopFrame] {
        buffer.append(contentsOf: chunk)
        var result: [WhoopFrame] = []
        var cursor = buffer.startIndex
        let headerSize = WhoopFrame.headerSize(family)
        while let start = buffer[cursor...].firstIndex(of: 0xAA) {
            cursor = start
            guard buffer.count - start >= headerSize else { break }
            guard let length = WhoopFrame.frameLength(Array(buffer[start..<(start + headerSize)]), family: family) else {
                cursor += 1
                continue
            }
            guard buffer.count - start >= length else { break }
            let end = start + length
            if let frame = WhoopFrame.decode(Array(buffer[start..<end]), family: family) {
                result.append(frame)
                cursor = end
            } else {
                cursor += 1
            }
        }
        if buffer[cursor...].firstIndex(of: 0xAA) == nil { buffer.removeAll(keepingCapacity: true) } else { buffer.removeFirst(cursor) }
        return result
    }
}
