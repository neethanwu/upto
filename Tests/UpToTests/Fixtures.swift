import Foundation
@testable import UpTo

enum Fixtures {
    static func claude(
        id: String, input: Int = 1, write: Int = 0, read: Int = 0, output: Int = 1,
        time: String = "2026-12-30T10:00:00.000Z", session: String = "s1"
    ) -> String {
        #"{"parentUuid":"p","isSidechain":false,"message":{"model":"claude-opus-5-5","id":"\#(id)","type":"message","role":"assistant","content":[{"type":"text","text":"hi"}],"usage":{"input_tokens":\#(input),"cache_creation_input_tokens":\#(write),"cache_read_input_tokens":\#(read),"output_tokens":\#(output)}},"requestId":"req_\#(id)","type":"assistant","uuid":"\#(UUID().uuidString)","timestamp":"\#(time)","sessionId":"\#(session)"}"#
    }

    static func codex(
        id: String, input: Int, cached: Int, output: Int, time: String = "2026-12-30T10:00:00.000Z"
    ) -> String {
        #"{"timestamp":"\#(time)","ordinal":17,"type":"token_usage_record","payload":{"thread_id":"t1","turn_id":"u1","session_id":"s1","response_id":"\#(id)","usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"cache_write_input_tokens":0,"output_tokens":\#(output),"reasoning_output_tokens":0,"total_tokens":\#(input + output)}}}"#
    }

    static let zstdLines = """
        KLUv/QRozAAAiDAxMjM0NTY3ODlhYmNkZWYKAQDZ/ymfS0QAAAABAP3/lE8gRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/\
        OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA\
        /f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAA\
        AQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQA\
        AAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQAC\
        RAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRAAAAAEA/f85AAJEAAAAAQD9/zkAAkQAAAABAP3/OQACRQAAAAEA3dE5\
        AAKU5Kz9
        """
}

/// A folder that is deleted when the test lets go of it.
final class TemporaryFolder {
    let path: String

    init() throws {
        path = NSTemporaryDirectory() + "upto-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}
