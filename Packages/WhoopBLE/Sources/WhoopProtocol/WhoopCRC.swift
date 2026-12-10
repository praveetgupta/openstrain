public enum WhoopCRC {
    public static func crc8(_ bytes: some Sequence<UInt8>) -> UInt8 {
        bytes.reduce(0) { checksum, byte in
            (0..<8).reduce(checksum ^ byte) { value, _ in
                (value << 1) ^ (value & 0x80 == 0 ? 0 : 0x07)
            }
        }
    }

    public static func modbus(_ bytes: some Sequence<UInt8>) -> UInt16 {
        reflected(bytes, seed: UInt16.max, polynomial: 0xA001)
    }

    public static func crc32(_ bytes: some Sequence<UInt8>) -> UInt32 {
        reflected(bytes, seed: UInt32.max, polynomial: 0xEDB8_8320) ^ .max
    }

    private static func reflected<Word: FixedWidthInteger>(
        _ bytes: some Sequence<UInt8>, seed: Word, polynomial: Word
    ) -> Word {
        bytes.reduce(seed) { checksum, byte in
            (0..<8).reduce(checksum ^ Word(byte)) { value, _ in
                (value >> 1) ^ (value & 1 == 0 ? 0 : polynomial)
            }
        }
    }
}
