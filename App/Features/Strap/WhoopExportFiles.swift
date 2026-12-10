import Compression
import Foundation
import WhoopProtocol

enum WhoopExportFiles {
    enum ReadError: LocalizedError {
        case invalidArchive, unsupportedArchive, tooLarge, noData

        var errorDescription: String? {
            switch self {
            case .invalidArchive: "The WHOOP ZIP is incomplete or damaged."
            case .unsupportedArchive: "Open the archive in Files and select the WHOOP CSV files directly."
            case .tooLarge: "Select WHOOP exports totaling less than 64 MB at a time."
            case .noData: "Choose a WHOOP ZIP or the physiological cycles, sleeps and workouts CSV files."
            }
        }
    }

    private static let limit = 64 * 1_024 * 1_024
    private static let csvNames: Set<String> = ["physiological_cycles.csv", "sleeps.csv", "workouts.csv"]

    static func read(_ urls: [URL]) throws -> [Data] {
        var remaining = limit
        var files: [Data] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let contents = try Data(contentsOf: url, options: .mappedIfSafe)
            guard contents.count <= limit else { throw ReadError.tooLarge }
            if url.pathExtension.lowercased() == "zip" {
                files += try unpack(contents, remaining: &remaining)
            } else {
                guard contents.count <= remaining else { throw ReadError.tooLarge }
                remaining -= contents.count
                files.append(contents)
            }
        }
        guard !files.isEmpty else { throw ReadError.noData }
        return files
    }

    private struct Entry {
        let method: Int
        let flags: Int
        let checksum: UInt32
        let compressed: Int
        let size: Int
        let start: Int

        init(_ bytes: Data, offset: Int) {
            method = bytes.word(offset + 10)
            flags = bytes.word(offset + 8)
            checksum = UInt32(bytes.word(offset + 16, width: 4))
            compressed = bytes.word(offset + 20, width: 4)
            size = bytes.word(offset + 24, width: 4)
            start = bytes.word(offset + 42, width: 4)
        }

        func extract(_ bytes: Data, before directory: Int) throws -> Data {
            guard (flags & 1) == 0, [0, 8].contains(method) else { throw ReadError.unsupportedArchive }
            guard start <= directory - 30, bytes.word(start, width: 4) == 0x0403_4B50,
                  bytes.word(start + 8) == method, bytes.word(start + 6) == flags else { throw ReadError.invalidArchive }
            let dataStart = start + 30 + bytes.word(start + 26) + bytes.word(start + 28)
            guard dataStart <= directory, compressed <= directory - dataStart else { throw ReadError.invalidArchive }
            let raw = bytes.subdata(in: dataStart..<(dataStart + compressed))
            let contents = try method == 0 ? raw : inflate(raw, size: size)
            guard contents.count == size, WhoopCRC.crc32(contents) == checksum else { throw ReadError.invalidArchive }
            return contents
        }

        private func inflate(_ raw: Data, size: Int) throws -> Data {
            var output = Data(count: size + 1)
            let decoded = output.withUnsafeMutableBytes { destination in
                raw.withUnsafeBytes { source in
                    guard let target = destination.bindMemory(to: UInt8.self).baseAddress,
                          let input = source.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return compression_decode_buffer(target, destination.count, input, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard size > 0, decoded == size else { throw ReadError.invalidArchive }
            output.removeLast()
            return output
        }
    }

    private static func unpack(_ bytes: Data, remaining: inout Int) throws -> [Data] {
        guard let end = endRecord(bytes), bytes.word(end + 4, width: 4) == 0 else { throw ReadError.invalidArchive }
        let directory = bytes.word(end + 16, width: 4)
        let length = bytes.word(end + 12, width: 4)
        let entryCount = bytes.word(end + 10)
        guard entryCount == bytes.word(end + 8), directory <= end, length == end - directory else { throw ReadError.unsupportedArchive }
        var cursor = directory
        var files: [Data] = []
        for _ in 0..<entryCount {
            guard cursor <= end - 46, bytes.word(cursor, width: 4) == 0x0201_4B50 else { throw ReadError.invalidArchive }
            let nameStart = cursor + 46
            let nameEnd = nameStart + bytes.word(cursor + 28)
            let next = nameEnd + bytes.word(cursor + 30) + bytes.word(cursor + 32)
            guard next <= end else { throw ReadError.invalidArchive }
            let path = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8)
            if let name = path?.split(separator: "/").last, csvNames.contains(name.lowercased()) {
                let entry = Entry(bytes, offset: cursor)
                guard entry.size <= remaining else { throw ReadError.tooLarge }
                files.append(try entry.extract(bytes, before: directory))
                remaining -= entry.size
            }
            cursor = next
        }
        guard cursor == end else { throw ReadError.invalidArchive }
        return files
    }

    private static func endRecord(_ bytes: Data) -> Int? {
        guard bytes.count >= 22 else { return nil }
        return stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1).first {
            bytes.word($0, width: 4) == 0x0605_4B50 && $0 + 22 + bytes.word($0 + 20) == bytes.count
        }
    }
}

private extension Data {
    /// Read only after validating the enclosing ZIP header or directory bounds.
    func word(_ offset: Int, width: Int = 2) -> Int {
        (0..<width).reduce(0) { $0 | (Int(self[offset + $1]) << ($1 * 8)) }
    }
}
