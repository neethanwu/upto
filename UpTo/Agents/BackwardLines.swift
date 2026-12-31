import Darwin

/// Reads a file from its last line backwards. What a session is doing now is written at the end
/// of a file that may be over 1 GB long.
enum BackwardLines {
    private static let firstBlock = 64 << 10
    private static let largestBlock = 4 << 20

    /// Calls `visit` with each line, newest first, until it returns false or `start` is reached.
    /// The line still being written, if any, is included; it won't decode and can be ignored.
    /// Returns where that line begins, which is the `start` for the next look at this file, or
    /// nil if the file can't be read.
    @discardableResult
    static func read(_ path: String, from start: Int64 = 0, visit: (UnsafeRawBufferPointer) -> Bool) -> Int64? {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let size = Int64(lseek(fd, 0, SEEK_END))
        var position = size
        var next: Int64?
        var blockSize = firstBlock
        /// The start of a line whose beginning is further back.
        var unfinished: [UInt8] = []

        while position > start {
            let count = Int(min(Int64(blockSize), position - start))
            position -= Int64(count)
            blockSize = min(blockSize * 2, largestBlock)

            var isRead = false
            let block = [UInt8](unsafeUninitializedCapacity: count + unfinished.count) { buffer, filled in
                isRead = pread(fd, buffer.baseAddress, count, position) == count
                _ = UnsafeMutableBufferPointer(rebasing: buffer[count...]).update(fromContentsOf: unfinished)
                filled = count + unfinished.count
            }
            guard isRead else { return next ?? position }

            let goOn = block.withUnsafeBytes { bytes -> Bool in
                var end = bytes.count
                // Everything after `count` was searched in the previous round.
                var searchEnd = count
                while let newline = lastNewline(in: bytes, before: searchEnd) {
                    if next == nil { next = position + Int64(newline) + 1 }
                    if newline + 1 < end, !visit(UnsafeRawBufferPointer(rebasing: bytes[(newline + 1)..<end])) { return false }
                    end = newline
                    searchEnd = newline
                }
                unfinished = Array(bytes[..<end])
                return true
            }
            guard goOn else { return next ?? size }
        }
        if !unfinished.isEmpty { _ = unfinished.withUnsafeBytes(visit) }
        return next ?? start
    }

    private static func lastNewline(in bytes: UnsafeRawBufferPointer, before end: Int) -> Int? {
        var index = end - 1
        while index >= 0 {
            if bytes[index] == 0x0a { return index }
            index -= 1
        }
        return nil
    }
}
