import Compression
import Foundation

/// Reads and writes zip files: `.mxl` scores and `.pipepack` sets. The Mac's
/// `unzip`, `zip` and `ditto` did this before, but iOS has none of them.
///
/// Files come from anywhere, so nothing in one is trusted: sizes are capped,
/// checksums checked, and a path can't lead outside the folder it's
/// unpacked into. No zip64, encryption, or methods other than stored and
/// deflated, none of which tune files use.
package struct ZipArchive {
    package struct Entry: Equatable {
        package var path: String
        package var isDirectory: Bool { path.hasSuffix("/") }
    }

    package enum ZipError: LocalizedError, Equatable {
        case notAZip, damaged, unsupported, missing(String), unsafePath(String), tooLarge

        package var errorDescription: String? {
            switch self {
            case .notAZip: return "It isn't a zip file."
            case .damaged: return "The file is damaged."
            case .unsupported: return "It's a kind of zip file PipePlayer can't read."
            case .missing(let path): return "“\(path)” isn't in it."
            case .unsafePath(let path): return "It holds a file with an unsafe path, “\(path)”."
            case .tooLarge: return "It's too large when unpacked."
            }
        }
    }

    /// Everything in one archive together, unpacked.
    package static let maxUnpackedSize = 200 * 1024 * 1024

    private struct Record {
        var entry: Entry
        var flags: Int
        var method: Int
        var crc: UInt32
        var packedSize: Int
        var size: Int
        /// The local header, contents and anything up to the next record.
        var stored: Range<Int>
        /// Its central directory header, as found.
        var header: Data
    }

    private let data: Data
    private let records: [Record]
    package var entries: [Entry] { records.map(\.entry) }

    // MARK: - Reading

    package init(data source: Data) throws {
        let data = Data(source) // so indices start at 0
        self.data = data
        let endSize = 22
        guard data.count >= endSize else { throw ZipError.notAZip }
        // The end record is last, before a comment of up to 64K.
        let earliest = max(0, data.count - endSize - 0xffff)
        guard let end = stride(from: data.count - endSize, through: earliest, by: -1).first(where: {
            data.le32($0) == 0x0605_4b50 && $0 + endSize + data.le16($0 + 20) <= data.count
        }) else { throw ZipError.notAZip }
        let count = data.le16(end + 10)
        let directoryStart = data.le32(end + 16)
        guard count != 0xffff, directoryStart != 0xffff_ffff else { throw ZipError.unsupported }
        guard directoryStart <= end else { throw ZipError.damaged }

        var found: [(record: Record, offset: Int)] = []
        var at = directoryStart
        for _ in 0..<count {
            guard at + 46 <= end, data.le32(at) == 0x0201_4b50 else { throw ZipError.damaged }
            let nameLength = data.le16(at + 28)
            let length = 46 + nameLength + data.le16(at + 30) + data.le16(at + 32)
            guard at + length <= end else { throw ZipError.damaged }
            let nameBytes = data[(at + 46)..<(at + 46 + nameLength)]
            guard let path = String(data: nameBytes, encoding: .utf8) ?? String(data: nameBytes, encoding: .isoLatin1) else {
                throw ZipError.damaged
            }
            found.append((Record(
                entry: Entry(path: path), flags: data.le16(at + 8), method: data.le16(at + 10),
                crc: UInt32(data.le32(at + 16)), packedSize: data.le32(at + 20), size: data.le32(at + 24),
                stored: 0..<0, header: data.subdata(in: at..<(at + length))
            ), data.le32(at + 42)))
            at += length
        }
        // Each record runs to the start of the next one in the file.
        let starts = found.map(\.offset).sorted()
        records = try found.map { item in
            let next = starts.first { $0 > item.offset } ?? directoryStart
            guard item.offset + 30 <= next, next <= directoryStart, data.le32(item.offset) == 0x0403_4b50 else { throw ZipError.damaged }
            var record = item.record
            record.stored = item.offset..<next
            return record
        }
    }

    package func contents(of path: String) throws -> Data {
        guard let record = records.first(where: { $0.entry.path == path }) else { throw ZipError.missing(path) }
        return try contents(of: record)
    }

    private func contents(of record: Record) throws -> Data {
        guard record.flags & 1 == 0, record.method == 0 || record.method == 8 else { throw ZipError.unsupported }
        guard record.size <= Self.maxUnpackedSize else { throw ZipError.tooLarge }
        let start = record.stored.lowerBound + 30 + data.le16(record.stored.lowerBound + 26) + data.le16(record.stored.lowerBound + 28)
        guard start + record.packedSize <= record.stored.upperBound else { throw ZipError.damaged }
        let packed = data.subdata(in: start..<(start + record.packedSize))
        let out: Data
        if record.method == 0 {
            out = packed
        } else if record.size == 0 {
            out = Data()
        } else {
            // One byte spare, so contents longer than stated show up.
            out = Self.run(compression_decode_buffer, on: packed, capacity: record.size + 1)
        }
        guard out.count == record.size, Self.crc32(out) == record.crc else { throw ZipError.damaged }
        return out
    }

    /// Unpacks everything into `folder`, creating it if needed. Checks every
    /// path and the total size before writing anything.
    package func extractAll(to folder: URL) throws {
        for path in entries.map(\.path) {
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0"),
                  !path.split(separator: "/").contains("..") else { throw ZipError.unsafePath(path) }
        }
        guard records.reduce(0, { $0 + $1.size }) <= Self.maxUnpackedSize else { throw ZipError.tooLarge }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // What `ditto` keeps Finder details in; no use to anyone here.
        for record in records where !record.entry.path.hasPrefix("__MACOSX/") {
            let url = folder.appendingPathComponent(record.entry.path)
            if record.entry.isDirectory {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents(of: record).write(to: url)
            }
        }
    }

    /// A record's bytes as they sit in the file (for tests).
    package func storedRecord(of path: String) -> Data? {
        records.first { $0.entry.path == path }.map { data.subdata(in: $0.stored) }
    }

    // MARK: - Writing

    /// This archive with one file's contents changed; every other record is
    /// copied exactly, in the same order.
    package func replacing(_ path: String, with contents: Data) throws -> Data {
        guard let target = records.firstIndex(where: { $0.entry.path == path }) else { throw ZipError.missing(path) }
        var out = Data()
        var offsets = [Int](repeating: 0, count: records.count)
        var headers = records.map(\.header)
        for index in records.indices.sorted(by: { records[$0].stored.lowerBound < records[$1].stored.lowerBound }) {
            offsets[index] = out.count
            let record = records[index]
            guard index == target else {
                out.append(data.subdata(in: record.stored))
                continue
            }
            let packed = Self.pack(contents)
            // Sizes go in the header now, not after the contents (flag bit 3).
            let flags = record.flags & ~8
            let nameLength = headers[index].le16(28)
            let name = headers[index].subdata(in: 46..<(46 + nameLength))
            out.appendLE32(0x0403_4b50)
            out.appendLE16(20)
            out.appendLE16(flags)
            out.appendLE16(packed.method)
            out.append(headers[index].subdata(in: 12..<16)) // date and time
            out.appendLE32(Int(packed.crc))
            out.appendLE32(packed.data.count)
            out.appendLE32(contents.count)
            out.appendLE16(nameLength)
            out.appendLE16(0)
            out.append(name)
            out.append(packed.data)
            headers[index].setLE16(flags, at: 8)
            headers[index].setLE16(packed.method, at: 10)
            headers[index].setLE32(Int(packed.crc), at: 16)
            headers[index].setLE32(packed.data.count, at: 20)
            headers[index].setLE32(contents.count, at: 24)
        }
        for index in headers.indices { headers[index].setLE32(offsets[index], at: 42) }
        return Self.finish(out, headers: headers)
    }

    /// A zip holding `folder` itself, as `ditto --keepParent` makes.
    package static func archive(folder: URL) throws -> Data {
        var out = Data()
        var headers: [Data] = []

        func add(_ url: URL, as path: String) throws {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey])
            let isDirectory = values.isDirectory == true
            guard isDirectory || values.isRegularFile == true else { return } // no links
            let contents = isDirectory ? Data() : try Data(contentsOf: url)
            let packed = pack(contents)
            let name = Data((isDirectory ? path + "/" : path).utf8)
            var shared = Data()
            shared.appendLE16(20)
            shared.appendLE16(0x800) // names are UTF-8
            shared.appendLE16(packed.method)
            shared.appendLE32(dosTime(values.contentModificationDate ?? Date()))
            shared.appendLE32(Int(packed.crc))
            shared.appendLE32(packed.data.count)
            shared.appendLE32(contents.count)
            shared.appendLE16(name.count)
            shared.appendLE16(0)
            var header = Data()
            header.appendLE32(0x0201_4b50)
            header.appendLE16(0x0314) // made on Unix, so permissions count
            header.append(shared)
            header.append(Data(count: 6))
            header.appendLE32(isDirectory ? 0o040755 << 16 | 0x10 : 0o100644 << 16)
            header.appendLE32(out.count)
            header.append(name)
            headers.append(header)
            out.appendLE32(0x0403_4b50)
            out.append(shared)
            out.append(name)
            out.append(packed.data)

            guard isDirectory else { return }
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                try add(child, as: path + "/" + child.lastPathComponent)
            }
        }

        try add(folder, as: folder.lastPathComponent)
        guard out.count < 0xffff_ffff, headers.count < 0xffff else { throw ZipError.tooLarge }
        return finish(out, headers: headers)
    }

    private static func finish(_ records: Data, headers: [Data]) -> Data {
        var out = records
        let start = out.count
        headers.forEach { out.append($0) }
        let length = out.count - start
        out.appendLE32(0x0605_4b50)
        out.appendLE32(0)
        out.appendLE16(headers.count)
        out.appendLE16(headers.count)
        out.appendLE32(length)
        out.appendLE32(start)
        out.appendLE16(0)
        return out
    }

    // MARK: - Compression

    /// Deflated, or stored when that's no smaller.
    private static func pack(_ contents: Data) -> (method: Int, crc: UInt32, data: Data) {
        let packed = contents.isEmpty ? Data() : run(compression_encode_buffer, on: contents, capacity: contents.count)
        return packed.isEmpty || packed.count >= contents.count
            ? (0, crc32(contents), contents)
            : (8, crc32(contents), packed)
    }

    private typealias Coder = (UnsafeMutablePointer<UInt8>, Int, UnsafePointer<UInt8>, Int, UnsafeMutableRawPointer?, compression_algorithm) -> Int

    /// Empty when it fails or doesn't fit.
    private static func run(_ coder: Coder, on input: Data, capacity: Int) -> Data {
        guard !input.isEmpty else { return Data() }
        var out = Data(count: capacity)
        let count = out.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                coder(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                      source.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        return out.prefix(count)
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xedb8_8320 ^ (value >> 1) : value >> 1 }
    }

    package static func crc32(_ data: Data) -> UInt32 {
        let table = crcTable
        return ~data.withUnsafeBytes { bytes in
            bytes.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) }
        }
    }

    /// Time in the low half, date in the high half; zip has no time zones.
    private static func dosTime(_ date: Date) -> Int {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = min(max((c.year ?? 1980) - 1980, 0), 127)
        let day = year << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
        return day << 16 | (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
    }
}

/// Zip's numbers are little-endian. Callers check the range first.
private extension Data {
    func le16(_ at: Int) -> Int { Int(self[startIndex + at]) | Int(self[startIndex + at + 1]) << 8 }
    func le32(_ at: Int) -> Int { le16(at) | le16(at + 2) << 16 }
    mutating func appendLE16(_ value: Int) { append(contentsOf: [UInt8(value & 0xff), UInt8(value >> 8 & 0xff)]) }
    mutating func appendLE32(_ value: Int) { appendLE16(value & 0xffff); appendLE16(value >> 16 & 0xffff) }
    mutating func setLE16(_ value: Int, at index: Int) {
        self[startIndex + index] = UInt8(value & 0xff)
        self[startIndex + index + 1] = UInt8(value >> 8 & 0xff)
    }
    mutating func setLE32(_ value: Int, at index: Int) { setLE16(value & 0xffff, at: index); setLE16(value >> 16 & 0xffff, at: index + 2) }
}
