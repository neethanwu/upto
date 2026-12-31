import XCTest
@testable import UpTo

final class LineStreamTests: XCTestCase {
    private final class Chunks: ByteSource {
        var chunks: [[UInt8]]
        init(_ chunks: [String]) { self.chunks = chunks.map { Array($0.utf8) } }

        func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
            guard !chunks.isEmpty else { return 0 }
            let count = min(chunks[0].count, buffer.count)
            buffer.copyBytes(from: chunks[0].prefix(count))
            chunks[0].removeFirst(count)
            if chunks[0].isEmpty { chunks.removeFirst() }
            return count
        }
    }

    private func lines(_ chunks: [String], tail: Bool = false) throws -> (lines: [String], consumed: Int64) {
        let stream = LineStream(source: Chunks(chunks), returnsUnterminatedTail: tail)
        var lines: [String] = []
        while let line = try stream.next() { lines.append(String(decoding: line, as: UTF8.self)) }
        return (lines, stream.consumed)
    }

    func testLinesSplitAcrossReads() throws {
        let result = try lines(["on", "e\ntw", "o\n\nthree\n"])
        XCTAssertEqual(result.lines, ["one", "two", "", "three"])
        XCTAssertEqual(result.consumed, 15)
    }

    func testHalfWrittenLineIsLeftForLater() throws {
        let result = try lines(["one\n{\"half"])
        XCTAssertEqual(result.lines, ["one"])
        XCTAssertEqual(result.consumed, 4)
        XCTAssertEqual(try lines(["one\ntwo"], tail: true).lines, ["one", "two"])
    }

    func testLineLongerThanAChunk() throws {
        let long = String(repeating: "x", count: 3 << 20)
        XCTAssertEqual(try lines(["a\n", long, "\nb\n"]).lines, ["a", long, "b"])
    }

    func testEnormousLineIsSkippedNotKept() throws {
        let part = String(repeating: "x", count: 1 << 20)
        let result = try lines(["a\n"] + Array(repeating: part, count: 40) + ["\nb\n"])
        XCTAssertEqual(result.lines, ["a", "b"])
        XCTAssertEqual(result.consumed, Int64(40 << 20) + 5, "every byte is accounted for")
    }
}

final class ZstdTests: XCTestCase {
    /// 5 MB of "0123456789abcdef\n" lines in under a kilobyte: far more output than one read holds.
    func testLargeOutputFromSmallInput() throws {
        let folder = try TemporaryFolder()
        let path = folder.path + "/lines.zst"
        try XCTUnwrap(Data(base64Encoded: Fixtures.zstdLines)).write(to: URL(fileURLWithPath: path))
        let stream = LineStream(source: try ZstdSource(path: path), returnsUnterminatedTail: true)
        var count = 0
        while let line = try stream.next() {
            XCTAssertEqual(String(decoding: line, as: UTF8.self), "0123456789abcdef")
            count += 1
        }
        XCTAssertEqual(count, 300_000)
    }

    func testDamagedFileThrows() throws {
        let folder = try TemporaryFolder()
        let path = folder.path + "/bad.zst"
        try Data("not zstd at all".utf8).write(to: URL(fileURLWithPath: path))
        let source = try ZstdSource(path: path)
        XCTAssertThrowsError(try withUnsafeTemporaryAllocation(byteCount: 64, alignment: 1) { try source.read(into: $0) })
    }
}

final class ParserTests: XCTestCase {
    private func parse<Record>(_ line: String, _ parser: (UnsafeRawBufferPointer) -> Record?) -> Record? {
        Array(line.utf8).withUnsafeBytes { parser($0) }
    }

    func testTimestamps() {
        XCTAssertEqual(Timestamp.seconds("2026-12-30T23:00:01.913Z"), 1_798_671_601)
        XCTAssertEqual(Timestamp.seconds("2026-12-04T13:32:20.026805202+00:00"), 1_796_391_140)
        XCTAssertEqual(Timestamp.seconds("2024-02-29T05:30:00+05:30"), 1_709_164_800)
        XCTAssertNil(Timestamp.seconds("yesterday"))
        XCTAssertNil(Timestamp.seconds("2026-12-30"))
    }

    func testClaudeCode() throws {
        let event = try XCTUnwrap(parse(Fixtures.claude(id: "msg_1", input: 2, write: 300, read: 4000, output: 50), ClaudeCodeParser.event))
        XCTAssertEqual(event.tokens, TokenCounts(input: 2, cacheWrite: 300, cacheRead: 4000, output: 50))
        XCTAssertEqual(event.tokens.headline, 352)

        // The same response again, for its next content block.
        let again = parse(Fixtures.claude(id: "msg_1", input: 2, write: 300, read: 4000, output: 50), ClaudeCodeParser.event)
        XCTAssertEqual(again?.key, event.key)
        XCTAssertNotEqual(parse(Fixtures.claude(id: "msg_2"), ClaudeCodeParser.event)?.key, event.key)
    }

    func testClaudeCodeIgnoresUsageQuotedInOtherRecords() {
        let quoted = #"{"type":"user","timestamp":"2026-12-30T10:00:00.000Z","message":{"id":"x","usage":{"input_tokens":9}},"note":{"type":"assistant"}}"#
        XCTAssertNil(parse(quoted, ClaudeCodeParser.event))
        let text = #"{"parentUuid":null,"message":{"content":"\"type\":\"assistant\" \"usage\":{"},"type":"user","timestamp":"2026-12-30T10:00:00.000Z"}"#
        XCTAssertNil(parse(text, ClaudeCodeParser.event))
    }

    func testCodexCachedTokensArePartOfInput() throws {
        let event = try XCTUnwrap(parse(Fixtures.codex(id: "resp_1", input: 1000, cached: 900, output: 30), CodexParser.event))
        XCTAssertEqual(event.tokens, TokenCounts(input: 100, cacheWrite: 0, cacheRead: 900, output: 30))
    }

    /// A subagent's file opens with its parent's running total. Counting it would count the parent twice.
    func testCodexIgnoresRunningTotals() {
        let inherited = #"{"timestamp":"2026-12-30T10:00:00.000Z","ordinal":3,"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":294000,"output_tokens":209,"total_tokens":294209},"last_token_usage":{"input_tokens":57000,"output_tokens":452,"total_tokens":57452}}}}"#
        XCTAssertNil(parse(inherited, CodexParser.event))
    }

    func testClaudeCodeCompactions() {
        func compaction(_ trigger: String) -> String {
            #"{"parentUuid":null,"type":"system","subtype":"compact_boundary","timestamp":"2026-12-30T10:00:00.000Z","compactMetadata":{"trigger":"\#(trigger)","preTokens":370000,"postTokens":50000}}"#
        }
        XCTAssertEqual(parse(compaction("auto"), ClaudeCodeParser.compaction)?.tokens, 370_000)
        XCTAssertNil(parse(compaction("manual"), ClaudeCodeParser.compaction), "says nothing about the limit")
    }

    func testCodexLimits() throws {
        func report(_ limit: String) -> String {
            #"{"timestamp":"2026-12-30T10:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{\#(limit)"primary":{"used_percent":34.0,"window_minutes":10080,"resets_at":1798900000},"secondary":{"used_percent":91.0,"window_minutes":300,"resets_at":1798700000}}}}"#
        }
        XCTAssertEqual(parse(report(#""limit_id":"codex","#), { CodexParser.mayReportLimits($0) ? true : nil }), true)
        XCTAssertNil(parse(report(#""limit_id":"codex_other","#), { CodexParser.mayReportLimits($0) ? true : nil }))
        let limits = try XCTUnwrap(CodexParser.limits(from: Data(report("").utf8))).limits
        XCTAssertEqual(limits.map(\.name), ["5-hour limit", "Weekly limit"])
        XCTAssertEqual(limits.map(\.isNearlyUsedUp), [true, false])
    }

    func testGrokBuild() {
        let ledger = #"{"sessionId":"s1","updatedAt":"2026-12-04T15:00:00Z","session":{"inputTokens":300},"turns":[{"turnId":"t1","turnNumber":1,"endedAt":"2026-12-04T14:59:00.026805202+00:00","inputTokens":300,"outputTokens":40,"cachedReadTokens":100,"cacheCreationTokens":0,"reasoningTokens":10,"modelCalls":3},{"turnNumber":2,"endedAt":"2026-12-04T15:00:00Z","inputTokens":5,"outputTokens":1},{"turnId":"t3","endedAt":null,"inputTokens":9}]}"#
        let events = GrokBuildParser.events(fromLedger: Data(ledger.utf8), sessionID: "folder")
        XCTAssertEqual(events.map(\.tokens), [
            TokenCounts(input: 200, cacheWrite: 0, cacheRead: 100, output: 40), TokenCounts(input: 5, output: 1),
        ])
        XCTAssertEqual(Set(events.map(\.key)).count, 2)
    }

    func testAntigravity() throws {
        // 1 { 1: 1797899116 }  9 { 2: 2318  3: 250  5: 26525  11: "resp" }
        let usage: [UInt8] = [0x10, 0x8e, 0x12, 0x18, 0xfa, 0x01, 0x28, 0x9d, 0xcf, 0x01, 0x5a, 0x04] + Array("resp".utf8)
        let time: [UInt8] = [0x08, 0xec, 0x86, 0xa7, 0xd9, 0x06]
        let metadata = [0x0a, UInt8(time.count)] + time + [0x4a, UInt8(usage.count)] + usage
        let event = metadata.withUnsafeBytes { AntigravityReader.event(metadata: $0, conversation: "c", step: 1) }
        XCTAssertEqual(event?.timestamp, 1_797_899_116)
        XCTAssertEqual(event?.tokens, TokenCounts(input: 2318, cacheWrite: 0, cacheRead: 26525, output: 250))
        // A cut-off message must not crash or invent numbers.
        for length in 0..<metadata.count {
            _ = Array(metadata.prefix(length)).withUnsafeBytes { AntigravityReader.event(metadata: $0, conversation: "c", step: 1) }
        }
    }
}
