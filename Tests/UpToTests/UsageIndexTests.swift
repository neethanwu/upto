import XCTest
@testable import UpTo

/// Replays the actions of `formal/UsageIndex.tla` against the real indexer and real files.
final class UsageIndexTests: XCTestCase {
    private var home: TemporaryFolder!
    private var indexPath: String { home.path + "/usage.sqlite" }
    private var project: String { home.path + "/.claude/projects/p" }

    override func setUpWithError() throws {
        home = try TemporaryFolder()
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() { home = nil }

    private func makeIndexer() -> UsageIndexer {
        UsageIndexer(files: SessionFiles(home: home.path), indexPath: indexPath)
    }

    private func now() -> String { Date().formatted(.iso8601) }

    private func append(_ text: String, to path: String) throws {
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try handle.close()
    }

    private func total(_ usage: [AgentUsage], _ agent: AgentKind = .claudeCode) -> TokenCounts {
        usage.first { $0.agent == agent }?.totals(in: UsageRange(days: 30)) ?? TokenCounts()
    }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    func testRandomHistoriesAreCountedExactly() async throws {
        for seed in 1...60 {
            try setUpWithError()
            var random = SeededGenerator(state: UInt64(seed))
            var indexer = makeIndexer()
            var name = 1
            var path = "\(project)/1.jsonl"
            var lines: [(id: Int, tokens: Int, text: String)] = []
            var halfLine: (id: Int, tokens: Int, text: String)?
            var sizes: [Int: Int] = [:]    // what each response has grown to
            var expected: [Int: Int] = [:] // what a scan has had the chance to see

            for step in 1...40 {
                switch Int.random(in: 0..<10, using: &random) {
                case 0...3: // StartLine, in two halves, so scans can land between them
                    guard halfLine == nil else { continue }
                    let id = Int.random(in: 0..<4, using: &random)
                    let tokens = sizes[id, default: 0] + Int.random(in: 0...2, using: &random) + 1
                    sizes[id] = tokens
                    let text = Fixtures.claude(id: "m\(id)", input: 0, output: tokens, time: now())
                    try append(String(text.prefix(text.count / 2)), to: path)
                    halfLine = (id, tokens, text)
                case 4...5: // FinishLine
                    guard let line = halfLine else { continue }
                    try append(String(line.text.dropFirst(line.text.count / 2)) + "\n", to: path)
                    lines.append(line)
                    halfLine = nil
                case 6: // Compress: same content, new name, new file
                    guard halfLine == nil, !lines.isEmpty else { continue }
                    name += 1
                    let moved = "\(project)/\(name).jsonl"
                    try append(lines.map { $0.text + "\n" }.joined(), to: moved)
                    try FileManager.default.removeItem(atPath: path)
                    path = moved
                case 7: // DropFirstLine: rewritten in place
                    guard halfLine == nil, lines.count > 1 else { continue }
                    lines.removeFirst()
                    let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
                    try handle.truncate(atOffset: 0)
                    handle.write(Data(lines.map { $0.text + "\n" }.joined().utf8))
                    try handle.close()
                case 8: // Quit and start again
                    indexer = makeIndexer()
                default:
                    for line in lines { expected[line.id] = max(expected[line.id] ?? 0, line.tokens) }
                    let counted = total(try await indexer.scan()).output
                    XCTAssertEqual(counted, Int64(expected.values.reduce(0, +)), "seed \(seed), step \(step)")
                }
            }
        }
    }

    func testOverlappingScansCountOnce() async throws {
        let text = (0..<2000).map { Fixtures.claude(id: "m\($0)", input: 1, output: 1, time: now()) + "\n" }.joined()
        try append(text, to: project + "/a.jsonl")
        _ = try await makeIndexer().scan()
        let results = try await withThrowingTaskGroup(of: [AgentUsage].self) { group in
            for _ in 0..<4 {
                let indexer = makeIndexer()
                group.addTask { try await indexer.scan() }
            }
            return try await group.reduce(into: [[AgentUsage]]()) { $0.append($1) }
        }
        for usage in results { XCTAssertEqual(total(usage).headline, 4000) }
    }

    func testSubagentsAreCountedButAddNoSession() async throws {
        try FileManager.default.createDirectory(atPath: project + "/s1/subagents", withIntermediateDirectories: true)
        try append(Fixtures.claude(id: "main", input: 0, output: 5, time: now()) + "\n", to: project + "/s1.jsonl")
        try append(Fixtures.claude(id: "sub", input: 0, output: 7, time: now()) + "\n", to: project + "/s1/subagents/agent-1.jsonl")
        let usage = try await makeIndexer().scan()
        XCTAssertEqual(total(usage).output, 12)
        XCTAssertEqual(usage[0].sessionCount(in: UsageRange(days: 1)), 1)
    }

    func testGrokSubagentIsAlreadyInItsParent() async throws {
        for (session, kind) in [("parent", "main"), ("child", "subagent")] {
            let folder = home.path + "/.grok/sessions/cwd/" + session
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try Data(#"{"session_kind":"\#(kind)"}"#.utf8).write(to: URL(fileURLWithPath: folder + "/summary.json"))
            try Data(#"{"sessionId":"\#(session)","turns":[{"turnId":"\#(session)-1","endedAt":"\#(now())","inputTokens":10,"outputTokens":1}]}"#.utf8)
                .write(to: URL(fileURLWithPath: folder + "/usage.json"))
        }
        let counted = total(try await makeIndexer().scan(), .grokBuild).headline
        XCTAssertEqual(counted, 11)
    }

    func testDamagedIndexIsRebuilt() async throws {
        try append(Fixtures.claude(id: "m", input: 0, output: 5, time: now()) + "\n", to: project + "/a.jsonl")
        try Data(repeating: 0x41, count: 8192).write(to: URL(fileURLWithPath: indexPath))
        let counted = total(try await makeIndexer().scan()).output
        XCTAssertEqual(counted, 5)
    }

    // MARK: - Days

    private func event(_ time: String, session: Int64 = 1, output: Int64 = 1) -> UsageEvent {
        UsageEvent(
            key: Int64.random(in: .min ... .max), agent: .codex, session: session,
            timestamp: Timestamp.seconds(time)!, tokens: TokenCounts(output: output)
        )
    }

    private func usage(_ events: [UsageEvent], now: String, zone: String) throws -> AgentUsage {
        let store = try UsageStore(path: indexPath)
        try store.commit(SessionRecords(responses: events), path: "f", cursor: ReadCursor(inode: 0, size: 0, modified: 0, offset: 0, fingerprint: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        let date = Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds(now)!))
        return try store.usage(for: [.codex], now: date, calendar: calendar)[0]
    }

    func testDaysFollowTheLocalClockInHalfHourZones() throws {
        // Midnight in Kolkata is 18:30 UTC.
        let usage = try usage(
            [event("2026-12-29T18:29:59Z", output: 1), event("2026-12-29T18:30:00Z", output: 10)],
            now: "2026-12-30T06:00:00Z", zone: "Asia/Kolkata"
        )
        XCTAssertEqual(usage.days.suffix(2).map(\.tokens.output), [1, 10])
        XCTAssertEqual(usage.hours.first?.tokens.output, 10)
    }

    func testDaysWhenClocksChange() throws {
        // 1 November 2026 has 25 hours in Los Angeles; its last hour starts at 07:00 UTC.
        let usage = try usage([event("2026-11-02T07:30:00Z")], now: "2026-11-02T07:45:00Z", zone: "America/Los_Angeles")
        XCTAssertEqual(usage.hours.count, 25)
        XCTAssertEqual(usage.hours.last?.tokens.output, 1)
        XCTAssertEqual(usage.days.last?.tokens.output, 1)
    }

    func testQuietDaysArePresentAndSessionsFollowTheRange() throws {
        let usage = try usage(
            [event("2026-12-30T01:00:00Z", session: 1), event("2026-12-28T01:00:00Z", session: 1), event("2026-12-25T01:00:00Z", session: 2)],
            now: "2026-12-30T12:00:00Z", zone: "UTC"
        )
        XCTAssertEqual(usage.buckets(in: UsageRange(days: 7)).map(\.tokens.output), [0, 1, 0, 0, 1, 0, 1])
        XCTAssertEqual(usage.sessionCount(in: UsageRange(days: 3)), 1)
        XCTAssertEqual(usage.sessionCount(in: UsageRange(days: 7)), 2)
    }

    // MARK: - Agents

    private func write(_ text: String, to path: String) throws {
        let path = home.path + "/" + path
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    func testCopilotCLI() async throws {
        func record(_ id: String, _ usage: String) -> String {
            #"{"type":"session.usage_record","data":{"usage":{"model":"m",\#(usage),"cost":1.0}},"id":"\#(id)","timestamp":"\#(now())"}"# + "\n"
        }
        try write(
            #"{"type":"user.message","data":{"content":"say \"session.usage_record\""},"id":"0","timestamp":"\#(now())"}"# + "\n"
                + record("1", #""inputTokens":1000,"outputTokens":30,"cacheReadTokens":600,"cacheWriteTokens":300,"reasoningTokens":20"#)
                + record("2", #""inputTokens":5,"outputTokens":1"#),
            to: ".copilot/session-state/s1/events.jsonl"
        )
        let usage = try await makeIndexer().scan()
        XCTAssertEqual(usage.map(\.agent), [.claudeCode, .copilot], "opened without using anything, and used")
        XCTAssertEqual(total(usage, .copilot), TokenCounts(input: 105, cacheWrite: 300, cacheRead: 600, output: 31))
    }

    func testGeminiCLI() async throws {
        func message(_ id: String, _ tokens: String?) -> String {
            #"{"id":"\#(id)","timestamp":"\#(now())","type":"gemini","content":"hi"\#(tokens.map { #","tokens":{\#($0)}"# } ?? "")}"#
        }
        let first = message("a", #""input":100,"output":10,"cached":60,"thoughts":5,"tool":2,"total":117"#)
        try write(
            #"{"sessionId":"s1","kind":"main"}"# + "\n" + message("a", nil) + "\n" + first + "\n" + first + "\n",
            to: ".gemini/tmp/project/chats/session-1.jsonl"
        )
        try write(
            #"{"sessionId":"s2","messages":[{"id":"u","timestamp":"\#(now())","type":"user","content":"hi"},\#(message("b", #""input":7,"output":1,"cached":0"#))]}"#,
            to: ".gemini/tmp/project/chats/session-2.json"
        )
        let usage = try await makeIndexer().scan()
        XCTAssertEqual(total(usage, .geminiCLI), TokenCounts(input: 42 + 7, cacheRead: 60, output: 15 + 1))
        XCTAssertEqual(usage.first { $0.agent == .geminiCLI }?.sessionsLastActive.count, 2)
    }

    func testPi() async throws {
        let time = now()
        func usage(_ input: Int) -> String {
            #""usage":{"input":\#(input),"output":4,"cacheRead":50,"cacheWrite":6,"totalTokens":\#(input + 60),"cost":{"total":0.1}}"#
        }
        let reply = #"{"type":"message","id":"1a2b3c4d","parentId":null,"timestamp":"\#(time)","message":{"role":"assistant","content":[],\#(usage(3))}}"# + "\n"
        try write(
            #"{"type":"session","version":3,"id":"s1","timestamp":"\#(time)","cwd":"/work"}"# + "\n" + reply
                + #"{"type":"compaction","id":"99999999","parentId":"1a2b3c4d","timestamp":"\#(time)","summary":"…",\#(usage(100))}"# + "\n",
            to: ".pi/agent/sessions/--work--/1.jsonl"
        )
        try write(reply, to: ".pi/agent/sessions/--work--/fork.jsonl")
        let total = total(try await makeIndexer().scan(), .pi)
        XCTAssertEqual(total, TokenCounts(input: 103, cacheWrite: 12, cacheRead: 100, output: 8))
    }

    func testOpenCode() async throws {
        let created = Int(Date().timeIntervalSince1970) * 1000
        func data(_ offset: Int, input: Int, role: String = "assistant", isFinished: Bool = true) -> String {
            let completed = isFinished ? ",\"completed\":\(created + offset + 500)" : ""
            return #"{"role":"\#(role)","time":{"created":\#(created + offset)\#(completed)},"tokens":{"input":\#(input),"output":10,"reasoning":5,"cache":{"read":100,"write":20}}}"#
        }
        try write("", to: ".local/share/opencode/opencode.db")
        let database = try SQLiteConnection(path: home.path + "/.local/share/opencode/opencode.db", flags: 0x6)
        try database.execute("""
            CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, data TEXT);
            CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT, type TEXT, data TEXT);
            INSERT INTO message VALUES ('1', 's1', '\(data(0, input: 1, role: "user"))'), ('2', 's1', '\(data(1, input: 1))'),
                ('3', 'a fork of s1', '\(data(1, input: 1))'), ('4', 's1', '\(data(2, input: 1000, isFinished: false))');
            INSERT INTO session_message VALUES ('5', 's2', 'assistant', '\(data(3, input: 7))'), ('6', 's2', 'user', '\(data(4, input: 9))');
            """)
        let indexer = makeIndexer()
        var total = total(try await indexer.scan(), .openCode)
        XCTAssertEqual(total, TokenCounts(input: 8, cacheWrite: 40, cacheRead: 200, output: 30))

        try database.execute("UPDATE message SET data = '\(data(2, input: 1000))', session_id = 's1 again' WHERE id = '4'")
        total = self.total(try await indexer.scan(), .openCode)
        XCTAssertEqual(total.input, 1008)
    }

    // MARK: - Limits

    func testNewestLimitsWinInAnyOrderUntilTheyStartAgain() throws {
        func report(_ time: String, _ used: Double, resets: String) -> LimitReport {
            LimitReport(agent: .codex, timestamp: Timestamp.seconds(time)!, limits: [
                UsageLimit(used: used, minutes: 300, resetsAt: Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds(resets)!)))
            ])
        }
        let old = report("2026-12-30T10:00:00Z", 0.2, resets: "2026-12-30T15:00:00Z")
        let new = report("2026-12-30T11:00:00Z", 0.9, resets: "2026-12-30T15:00:00Z")
        for (index, order) in [[old, new], [new, old], [new, old, new]].enumerated() {
            let store = try UsageStore(path: indexPath + "\(index)")
            for report in order {
                try store.commit(SessionRecords(limits: report), path: "f", cursor: ReadCursor(inode: 0, size: 0, modified: 0, offset: 0, fingerprint: 0))
            }
            func limits(at time: String) throws -> [Double] {
                try store.usage(for: [.codex], now: Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds(time)!)))[0].limits.map(\.used)
            }
            XCTAssertEqual(try limits(at: "2026-12-30T12:00:00Z"), [0.9])
            XCTAssertEqual(try limits(at: "2026-12-30T15:00:01Z"), [])
        }
    }

    func testCompactionSizeIsTheLargestOfThePastWeek() throws {
        let store = try UsageStore(path: indexPath)
        let now = Date(timeIntervalSince1970: 1_798_700_000)
        XCTAssertNil(try store.compactionSize(now: now))
        let day: Int64 = 86_400
        let compactions = [(8, 900), (6, 370), (1, 220)].map { Compaction(timestamp: 1_798_700_000 - day * $0.0, tokens: $0.1) }
        try store.commit(SessionRecords(compactions: compactions), path: "f", cursor: ReadCursor(inode: 0, size: 0, modified: 0, offset: 0, fingerprint: 0))
        XCTAssertEqual(try store.compactionSize(now: now), 370)
    }
}

final class OpenedAgentTests: XCTestCase {
    func testAgentsOpenedLately() throws {
        let home = try TemporaryFolder()
        func session(_ path: String, daysAgo: Double) throws {
            let path = home.path + "/" + path
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: path)
        }
        try session(".grok/sessions/project", daysAgo: 4)
        try session(".codex/sessions/2025", daysAgo: 200)
        try session(".claude/projects/.hidden", daysAgo: 0)
        XCTAssertEqual(SessionFiles(home: home.path).agentsOpened(since: Date().addingTimeInterval(-30 * 86_400)), [.grokBuild])
    }
}
