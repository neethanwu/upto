import Darwin
import Foundation

/// Where bytes come from: a plain file, or a zstd archive being decompressed.
protocol ByteSource: AnyObject {
    /// Fills up to `buffer.count` bytes. Returns 0 at the end.
    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int
}

struct ReadError: Error {
    let message: String
}

final class FileSource: ByteSource {
    private let fd: Int32

    init(path: String, offset: Int64) throws {
        fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadError(message: "open \(path): errno \(errno)") }
        if offset > 0 { lseek(fd, offset, SEEK_SET) }
    }

    deinit { close(fd) }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        while true {
            let count = Darwin.read(fd, buffer.baseAddress, buffer.count)
            if count >= 0 { return count }
            if errno != EINTR { throw ReadError(message: "read: errno \(errno)") }
        }
    }

    /// Hash of the bytes just before `offset`. If it changes, the file was rewritten rather
    /// than appended to, and the saved offset no longer means anything.
    static func fingerprint(path: String, endingAt offset: Int64) -> Int64 {
        let length = Int(min(offset, 64))
        guard length > 0 else { return 0 }
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        return withUnsafeTemporaryAllocation(byteCount: length, alignment: 1) { buffer in
            guard pread(fd, buffer.baseAddress, length, offset - Int64(length)) == length else { return 0 }
            return StableHash.of(bytes: UnsafeRawBufferPointer(buffer))
        }
    }
}

/// Reads a file line by line in constant memory: one chunk, plus the current line if it is
/// longer than a chunk. Session files reach well over 1 GB, so nothing here may scale with
/// the size of the file.
final class LineStream {
    /// Bytes up to and including the newline of the last line returned.
    private(set) var consumed: Int64 = 0

    private static let chunk = 1 << 20
    /// No usage record comes near this. Longer lines (embedded images) are skipped, not kept.
    private static let longestLine = 32 << 20

    private let source: ByteSource
    /// A finished archive has no writer left, so its last line counts even without a newline.
    /// In a live file an unterminated line is still being written and must be left for later.
    private let returnsUnterminatedTail: Bool
    private var buffer = Pages.allocate(LineStream.chunk)
    private var lineStart = 0
    private var searchFrom = 0
    private var filled = 0
    private var skippingLine = false
    private var atEnd = false

    init(source: ByteSource, returnsUnterminatedTail: Bool) {
        self.source = source
        self.returnsUnterminatedTail = returnsUnterminatedTail
    }

    deinit { Pages.free(buffer) }

    /// The next line without its newline. The bytes are only valid until the next call.
    func next() throws -> UnsafeRawBufferPointer? {
        while true {
            if let newline = memchr(buffer.baseAddress! + searchFrom, 0x0a, filled - searchFrom) {
                let end = UnsafeRawPointer(newline) - UnsafeRawPointer(buffer.baseAddress!)
                let line = UnsafeRawBufferPointer(rebasing: buffer[lineStart..<end])
                consumed += Int64(line.count + 1)
                lineStart = end + 1
                searchFrom = lineStart
                if skippingLine {
                    skippingLine = false
                    continue
                }
                return line
            }
            searchFrom = filled

            if atEnd {
                guard returnsUnterminatedTail, filled > lineStart, !skippingLine else { return nil }
                let line = UnsafeRawBufferPointer(rebasing: buffer[lineStart..<filled])
                consumed += Int64(line.count)
                lineStart = filled
                return line
            }
            try refill()
        }
    }

    private func refill() throws {
        if skippingLine || filled - lineStart > Self.longestLine {
            skippingLine = true
            consumed += Int64(filled - lineStart)
            lineStart = 0
            filled = 0
        } else if lineStart > 0 {
            memmove(buffer.baseAddress!, buffer.baseAddress! + lineStart, filled - lineStart)
            filled -= lineStart
            lineStart = 0
        }
        searchFrom = filled

        if filled == buffer.count {
            let larger = Pages.allocate(buffer.count * 2)
            memcpy(larger.baseAddress!, buffer.baseAddress!, filled)
            Pages.free(buffer)
            buffer = larger
        }
        let count = try source.read(into: UnsafeMutableRawBufferPointer(rebasing: buffer[filled...]))
        filled += count
        atEnd = count == 0
    }
}

/// Memory straight from the kernel. `malloc` keeps large blocks for reuse after they are freed,
/// which left the app about 100 MB larger after its first index.
private enum Pages {
    static func allocate(_ size: Int) -> UnsafeMutableRawBufferPointer {
        let pages = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let pages, pages != MAP_FAILED else { fatalError("out of memory") }
        return UnsafeMutableRawBufferPointer(start: pages, count: size)
    }

    static func free(_ buffer: UnsafeMutableRawBufferPointer) { munmap(buffer.baseAddress, buffer.count) }
}

extension UnsafeRawBufferPointer {
    func contains(_ needle: StaticString) -> Bool {
        guard let baseAddress, count >= needle.utf8CodeUnitCount else { return false }
        return memmem(baseAddress, count, needle.utf8Start, needle.utf8CodeUnitCount) != nil
    }

    func hasPrefix(_ prefix: StaticString) -> Bool {
        guard let baseAddress, count >= prefix.utf8CodeUnitCount else { return false }
        return memcmp(baseAddress, prefix.utf8Start, prefix.utf8CodeUnitCount) == 0
    }

    func decode<T: Decodable>(_ type: T.Type) -> T? {
        guard let baseAddress else { return nil }
        let data = Data(
            bytesNoCopy: UnsafeMutableRawPointer(mutating: baseAddress), count: count, deallocator: .none
        )
        return try? JSONDecoder().decode(type, from: data)
    }
}
