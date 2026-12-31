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
