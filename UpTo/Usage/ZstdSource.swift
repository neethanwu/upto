import CZstd
import Foundation

/// Decompresses a `.zst` file as it is read. Codex compresses its older session files this way.
final class ZstdSource: ByteSource {
    private let file: FileSource
    private let stream: OpaquePointer
    private let compressed = UnsafeMutableRawBufferPointer.allocate(byteCount: ZSTD_DStreamInSize(), alignment: 16)
    private var input: ZSTD_inBuffer
    private var isAtEnd = false

    init(path: String) throws {
        file = try FileSource(path: path, offset: 0)
        guard let stream = ZSTD_createDStream() else { throw ReadError(message: "zstd: out of memory") }
        self.stream = stream
        input = ZSTD_inBuffer(src: compressed.baseAddress, size: 0, pos: 0)
    }

    deinit {
        ZSTD_freeDStream(stream)
        compressed.deallocate()
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        var output = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
        while output.pos == 0 {
            if input.pos == input.size, !isAtEnd {
                input.size = try file.read(into: compressed)
                input.pos = 0
                isAtEnd = input.size == 0
            }
            // Also called once more after the last input, to collect output still held back.
            let result = ZSTD_decompressStream(stream, &output, &input)
            if ZSTD_isError(result) != 0 {
                throw ReadError(message: "zstd: \(String(cString: ZSTD_getErrorName(result)))")
            }
            if isAtEnd { break }
        }
        return output.pos
    }
}
