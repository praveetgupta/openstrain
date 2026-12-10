import Foundation
import Testing
@testable import WhoopProtocol

struct WhoopProtocolTests {
    @Test func standardChecksums() {
        let bytes = Array("123456789".utf8)
        #expect(WhoopCRC.crc8(bytes) == 0xF4)
        #expect(WhoopCRC.modbus(bytes) == 0x4B37)
        #expect(WhoopCRC.crc32(bytes) == 0xCBF4_3926)
    }

    @Test func helloWireBytes() throws {
        let gen5: [UInt8] = [0xAA, 1, 8, 0, 0, 1, 0xE6, 0x71, 0x23, 1, 0x91, 1, 0x36, 0x3E, 0x5C, 0x8D]
        #expect(WhoopCommand.hello.encode(for: .whoop5, sequence: 1) == gen5)
        let gen4 = try #require(WhoopCommand.hello.encode(for: .whoop4, sequence: 1))
        #expect(Array(gen4.prefix(4)) == [0xAA, 8, 0, 0xA8])
        #expect(WhoopFrame.decode(gen4, family: .whoop4)?.inner == [0x23, 1, 0x23, 0])
        #expect(WhoopFrame.decode(gen5, family: .whoop5)?.inner == [0x23, 1, 0x91, 1])
        #expect(WhoopFrame.decode(gen4, family: .whoop5) == nil)
        #expect(WhoopFrame.decode(gen5, family: .whoop4) == nil)
    }

    @Test(arguments: [WhoopDeviceFamily.whoop4, .whoop5])
    func reassemblesSplitConcatenatedAndCorruptFrames(family: WhoopDeviceFamily) throws {
        let first = try #require(WhoopFrame(inner: [0x2F, 1, 4, 0xAA, 1, 2, 3, 4]))
        let second = try #require(WhoopFrame(inner: [0x24, 0, 0x1A, 4]))
        let wire = try #require(first.encoded(for: family))
        let tail = try #require(second.encoded(for: family))
        var corrupted = tail
        corrupted[corrupted.count - 1] ^= 1
        var reassembly = WhoopFrameBuffer(family: family)
        #expect(reassembly.append([0, 0xAA, 0, 0, 0] + Array(wire.prefix(6))).isEmpty)
        #expect(reassembly.append(Array(wire.dropFirst(6)) + corrupted + tail) == [first, second])
        #expect(WhoopFrame.decode(corrupted, family: family) == nil)
        var headerCorrupt = tail
        headerCorrupt[family == .whoop5 ? 6 : 3] ^= 1
        #expect(WhoopFrame.decode(headerCorrupt, family: family) == nil)
        #expect(reassembly.append(headerCorrupt + tail) == [second])
    }

    @Test func handlesHeartRateFlagsAndUnits() throws {
        let value = try #require(StandardHRMeasurement([0x1F, 44, 1, 7, 0, 0, 4, 232, 3]))
        #expect(value.bpm == 300)
        #expect(value.contact == .detected)
        #expect(value.energyKilojoules == 7)
        #expect(value.rawRR == [1_024, 1_000])
        #expect(RRUnitMode.auto.normalize(value.rawRR, family: .whoop4) == [1_000, 976.5625])
        #expect(RRUnitMode.auto.normalize(value.rawRR, family: .whoop5) == [1_024, 1_000])
        #expect(StandardHRMeasurement([4, 65])?.contact == .absent)
        #expect(StandardHRMeasurement([0, 65])?.contact == .unsupported)
        #expect(StandardHRMeasurement([17, 60]) == nil)
        #expect(StandardHRMeasurement([16, 60, 1]) == nil)
        #expect(StandardHRMeasurement([8, 60]) == nil)
        #expect(BatteryMeasurement([100])?.percent == 100)
        #expect(BatteryMeasurement([101]) == nil)
        #expect(BatteryMeasurement([1, 2]) == nil)
    }

    @Test func validatesAutomaticUnitsAgainstClockAndPreservesOverride() {
        var detected = RRUnitValidator(family: .whoop5)
        var forced = RRUnitValidator(mode: .milliseconds, family: .whoop5)
        for _ in 0..<61 {
            _ = detected.normalize([1_024], elapsed: 1)
            _ = forced.normalize([1_024], elapsed: 1)
        }
        #expect(detected.resolved == .sig1024Hz)
        #expect(forced.resolved == .milliseconds)
        var standard = RRUnitValidator(family: .standard)
        for _ in 0..<61 { _ = standard.normalize([1_000], elapsed: 1) }
        #expect(standard.resolved == .milliseconds)
        var sparse = RRUnitValidator(family: .whoop5)
        for _ in 0..<100 { _ = sparse.normalize([1_024], elapsed: 10) }
        #expect(sparse.resolved == .milliseconds)
    }

    @Test(arguments: WhoopDeviceFamily.allCases)
    func exactCommandAllowlist(family: WhoopDeviceFamily) throws {
        let gen4: Set<UInt8> = [0x07, 0x0E, 0x16, 0x1A, 0x22, 0x23, 0x42, 0x45, 0x4F]
        let gen5: Set<UInt8> = [0x0E, 0x13, 0x16, 0x1A, 0x22, 0x42, 0x45, 0x91]
        let expected = family == .whoop4 ? gen4 : (family == .whoop5 ? gen5 : [])
        #expect(Set((UInt8.min...UInt8.max).filter { WhoopCommand.isAllowed(opcode: $0, family: family) }) == expected)
        if family == .standard {
            #expect(WhoopCommand.haptic(.single).encode(for: family, sequence: 0) == nil)
        } else {
            let wire = try #require(WhoopCommand.haptic(.triple).encode(for: family, sequence: 7))
            let frame = try #require(WhoopFrame.decode(wire, family: family))
            #expect(frame.sequence == 7)
            #expect(frame.body[family == .whoop5 ? 11 : 1] == (family == .whoop5 ? 2 : 3))
        }
    }

    @Test(arguments: [WhoopDeviceFamily.whoop4, .whoop5])
    func decodesBiometricHistory(family: WhoopDeviceFamily) throws {
        let gen5 = family == .whoop5
        var bytes = Array(repeating: UInt8(0), count: gen5 ? 112 : 96)
        bytes[0] = 0x2F
        bytes[1] = gen5 ? 18 : 24
        bytes.replaceSubrange(7..<11, with: UInt32(1_780_000_000).wireBytes)
        bytes.replaceSubrange(11..<13, with: UInt16(16_384).wireBytes)
        let hr = gen5 ? 14 : 17
        bytes[hr] = 62
        bytes[hr + 1] = 1
        bytes.replaceSubrange((hr + 2)..<(hr + 4), with: UInt16(1_024).wireBytes)
        let frame = try #require(WhoopFrame(inner: bytes))
        let record = try #require(WhoopHistoryDecoder.decode(frame, family: family))
        #expect(record.timestamp.timeIntervalSince1970 == 1_780_000_000.5)
        #expect(record.bpm == 62)
        #expect(record.rrMilliseconds == [gen5 ? 1_000 : 1_024])
        bytes[hr + 1] = 5
        #expect(WhoopHistoryDecoder.decode(try #require(WhoopFrame(inner: bytes)), family: family) == nil)
    }

    @Test func separatesEmptyCompletionAndNonLockTimeoutFromFirmwareFallback() {
        let start = Date(timeIntervalSince1970: 5)
        let recent = start.addingTimeInterval(14)
        let expired = start.addingTimeInterval(15)
        var locked = WhoopOffloadStateMachine(family: .whoop5)
        locked.identified(firmware: "50.43.3.0")
        locked.helloSucceeded()
        locked.batterySucceeded()
        let began = locked.begin(at: start)
        let duplicate = locked.begin(at: start)
        #expect(began)
        #expect(!duplicate)
        locked.observedLiveRR(at: recent)
        var empty = locked
        empty.complete(reachedBatchBoundary: false)
        #expect(empty.state == .nothingBanked)
        var old = locked
        old.identified(firmware: "50.42.9.0")
        old.checkTimeout(at: expired)
        #expect(old.state == .timedOut(records: 0))
        var undecoded = locked
        undecoded.receivedHistoryPacket(at: recent, decoded: false)
        undecoded.checkTimeout(at: recent.addingTimeInterval(15))
        #expect(undecoded.state == .timedOut(records: 0))
        locked.checkTimeout(at: expired)
        #expect(locked.state == .liveOnlyFallback(reason: .firmwareHistoryGated))
        let retry = locked.begin(at: expired)
        #expect(!retry)
    }

    @Test func liveRMSSDUsesAdjacentBeatsAndExpires() {
        var rolling = RollingRMSSD()
        let end = Date(timeIntervalSince1970: 100)
        rolling.append(TimedRR.intervals([1_000, 1_050, 1_000, 1_050], endingAt: end), now: end)
        #expect(rolling.milliseconds == 50)
        rolling.append([], now: end.addingTimeInterval(61))
        #expect(rolling.milliseconds == nil)
    }

    @Test func accessorySetupServiceUUIDsIncludeStandardHeartRate() {
        #expect(WhoopDeviceFamily.whoop5.accessoryServiceUUIDs == ["FD4B0001-CCE1-4033-93CE-002D5875F58A", "180D"])
        #expect(WhoopDeviceFamily.whoop4.accessoryServiceUUIDs == ["61080001-8D6D-82B8-614A-1C8CB0F8DCC6", "180D"])
        #expect(WhoopDeviceFamily.standard.accessoryServiceUUIDs == ["180D"])
    }
}
