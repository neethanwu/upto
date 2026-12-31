import XCTest
@testable import UpTo

final class BackwardLinesTests: XCTestCase {
    func testReadsTheSameLinesAsReadingForwards() throws {
        let folder = try TemporaryFolder()
        let path = folder.path + "/log"
        for round in 0..<40 {
            // Short lines, empty lines, and lines longer than several blocks.
            let lines = (0..<Int.random(in: 0...60)).map { index in
                String(repeating: "x", count: [0, 5, 900, 70_000, 400_000].randomElement()! * (index % 7 == 0 ? 1 : 0)) + "\(index)"
            }
            let isUnfinished = round % 2 == 0
            let text = lines.joined(separator: "\n") + (isUnfinished || lines.isEmpty ? "" : "\n")
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))

            var seen: [String] = []
            let next = BackwardLines.read(path) { seen.append(String(decoding: $0, as: UTF8.self)); return true }
            XCTAssertEqual(seen, lines.reversed())
            // The next look starts with the line that wasn't finished.
            let unfinished = isUnfinished ? lines.last?.utf8.count ?? 0 : 0
            XCTAssertEqual(next, Int64(text.utf8.count - unfinished))
        }
    }

    func testStopsWhenTold() throws {
        let folder = try TemporaryFolder()
        try Data("a\nb\nc\n".utf8).write(to: URL(fileURLWithPath: folder.path + "/log"))
        var seen: [String] = []
        XCTAssertEqual(BackwardLines.read(folder.path + "/log") { seen.append(String(decoding: $0, as: UTF8.self)); return seen.count < 2 }, 6)
        XCTAssertEqual(seen, ["c", "b"])
        XCTAssertNil(BackwardLines.read(folder.path + "/none") { _ in true })
    }
}

final class CodexSessionTests: XCTestCase {
    private static func line(_ type: String, _ payload: String, second: Int) -> String {
        String(format: #"{"timestamp":"2026-12-30T10:%02d:%02d.000Z","type":"%@","payload":{%@}}"#, second / 60, second % 60, type, payload)
    }

    func testOpening() throws {
        let folder = try TemporaryFolder()
        let log = folder.path + "/log.jsonl"
        for (source, isSubagent) in [(#""cli""#, false), (#"{"subagent":{"thread_spawn":{"depth":1}}}"#, true)] {
            let line = Self.line("session_meta", #""id":"t","cwd":"/work/shop","source":\#(source)"#, second: 0)
            try Data((line + "\n").utf8).write(to: URL(fileURLWithPath: log))
            let opening = CodexSessions.opening(of: log)
            XCTAssertEqual(opening?.folder, "/work/shop")
            XCTAssertEqual(opening?.isSubagent, isSubagent)
        }
        XCTAssertNil(CodexSessions.opening(of: folder.path + "/none"))
    }

    /// Looking at a log while it grows, at any moment and even in the middle of a line, must
    /// give the same answer as reading the finished log at once.
    func testLookingWhileTheLogGrows() throws {
        let folder = try TemporaryFolder()
        for round in 0..<60 {
            let log = folder.path + "/\(round).jsonl"
            FileManager.default.createFile(atPath: log, contents: nil)
            let file = try FileHandle(forWritingTo: URL(fileURLWithPath: log))
            defer { try? file.close() }

            var expected = CodexSessions.Progress()
            var seen: CodexSessions.Progress?
            func look() throws {
                seen = CodexSessions.progress(inLog: log, size: Int64(try file.offset()), after: seen)
            }
            for second in 1...40 {
                let now = Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds("2026-12-30T10:00:00Z")! + Int64(second)))
                let text: String
                switch Int.random(in: 0..<7) {
                case 0:
                    text = Self.line("event_msg", #""type":"task_started","model_context_window":1000"#, second: second)
                    expected.isWorking = true
                    expected.since = now
                    expected.question = nil
                    expected.askedAt = nil
                case 1:
                    text = Self.line("event_msg", #""type":"\#(Bool.random() ? "task_complete" : "turn_aborted")""#, second: second)
                    expected.isWorking = false
                    expected.since = now
                    expected.question = nil
                    expected.askedAt = nil
                case 2:
                    text = Self.line("event_msg", #""type":"token_count","info":{"last_token_usage":{"total_tokens":\#(second)},"model_context_window":1000}"#, second: second)
                    expected.context = .init(tokens: Int64(second), limit: 1000)
                case 3 where expected.question == nil:
                    text = Self.line("response_item", #""type":"function_call","name":"request_user_input","call_id":"q\#(second)""#, second: second)
                    expected.question = "q\(second)"
                    expected.askedAt = now
                case 4 where expected.question != nil:
                    text = Self.line("response_item", #""type":"function_call_output","call_id":"\#(expected.question!)""#, second: second)
                    expected.question = nil
                    expected.askedAt = nil
                default:
                    text = Self.line("response_item", #""type":"function_call_output","call_id":"other","output":"\"type\":\"task_complete\"""#, second: second)
                }
                let bytes = Data((text + "\n").utf8)
                let half = Int.random(in: 0..<bytes.count)
                file.write(bytes.prefix(half))
                if Int.random(in: 0..<3) == 0 { try look() }
                file.write(bytes.dropFirst(half))
                if Int.random(in: 0..<3) == 0 { try look() }
            }
            try look()
            let size = Int64(try file.offset())
            expected.end = size
            XCTAssertEqual(seen, expected)
            XCTAssertEqual(CodexSessions.progress(inLog: log, size: size), expected)
        }
    }
}

final class ClaudeCodeSessionTests: XCTestCase {
    private func write(_ text: String, _ path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    func testStateTitleAndContext() throws {
        let home = try TemporaryFolder()
        let now = Int(Date().timeIntervalSince1970 * 1000)
        func session(_ file: String, pid: Int32, startedAt: Int, id: String, status: String, source: String = "auto") throws {
            try write(#"{"pid":\#(pid),"sessionId":"\#(id)","cwd":"/work/my.shop","startedAt":\#(startedAt),"name":"Fix cart","nameSource":"\#(source)","status":"\#(status)","waitingFor":"permission prompt","statusUpdatedAt":\#(now - 60_000)}"#, home.path + "/.claude/sessions/\(file).json")
        }
        try session("1", pid: getpid(), startedAt: now, id: "a", status: "waiting")
        try session("2", pid: getpid(), startedAt: now, id: "b", status: "busy", source: "derived")
        try session("3", pid: getpid(), startedAt: now - 86_400_000 * 400, id: "reused pid", status: "busy")
        try session("4", pid: 999_999, startedAt: now, id: "crashed", status: "busy")
        try write([
            Fixtures.claude(id: "m1", input: 5, write: 10, read: 85, output: 0),
            Fixtures.claude(id: "m2", input: 1, write: 100, read: 95, output: 4),
            #"{"type":"user","message":"a later line that says nothing about size"}"#,
        ].joined(separator: "\n") + "\n", home.path + "/.claude/projects/-work-my-shop/a.jsonl")
        // This one began in another folder, and was compacted after its last request.
        try write([
            Fixtures.claude(id: "m3", read: 900),
            #"{"parentUuid":null,"type":"system","subtype":"compact_boundary","timestamp":"2026-12-30T10:00:00.000Z","compactMetadata":{"trigger":"auto","preTokens":902,"postTokens":70}}"#,
        ].joined(separator: "\n") + "\n", home.path + "/.claude/projects/-elsewhere/b.jsonl")

        var reader = ClaudeCodeSessions(home: home.path)
        let sessions = reader.sessions(withContext: true, fullAt: 400).sorted { $0.sessionID < $1.sessionID }
        XCTAssertEqual(sessions.map(\.sessionID), ["a", "b"])
        XCTAssertEqual(sessions.map(\.state), [.needsYou, .working])
        XCTAssertEqual(sessions.map(\.title), ["Fix cart", nil])
        XCTAssertEqual(sessions.map(\.project), ["my.shop", "my.shop"])
        XCTAssertEqual(sessions.map { $0.context?.tokens }, [200, 70])
        XCTAssertEqual(sessions[0].context?.fraction, 0.5)
        XCTAssertNil(reader.sessions(withContext: false, fullAt: nil)[0].context)
    }

    func testAContextLargerThanTheLimitHasNoPercentage() {
        XCTAssertNil(AgentSession.Context(tokens: 500, limit: 400).fraction)
        XCTAssertNil(AgentSession.Context(tokens: 500, limit: nil).fraction)
        XCTAssertTrue(AgentSession.Context(tokens: 350, limit: 400).isNearlyFull)
    }
}

final class OtherSessionTests: XCTestCase {
    func testGrokBuild() throws {
        let folder = try TemporaryFolder()
        let log = folder.path + "/events.jsonl"
        func progress(_ events: [String]) throws -> GrokBuildSessions.Progress? {
            let lines = events.enumerated().map { #"{"ts":"2026-12-30T10:00:0\#($0).000Z",\#($1)}"# + "\n" }
            try Data(lines.joined().utf8).write(to: URL(fileURLWithPath: log))
            return GrokBuildSessions.progress(inLog: log)
        }
        let start = Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds("2026-12-30T10:00:00Z")!))
        let turn = [#""type":"turn_started""#, #""type":"phase_changed","phase":"waiting_for_model""#]
        XCTAssertEqual(try progress(turn + [#""type":"mcp_server_connected""#]), .init(state: .working, since: start))
        XCTAssertEqual(try progress(turn + [#""type":"permission_requested""#]), .init(state: .needsYou, since: start.addingTimeInterval(2)))
        XCTAssertEqual(try progress(turn + [#""type":"permission_requested""#, #""type":"permission_resolved""#])?.state, .working)
        XCTAssertEqual(try progress(turn + [#""type":"turn_ended""#])?.state, .idle)
        XCTAssertNil(try progress([#""type":"mcp_server_connected""#]))
    }

    func testAntigravity() throws {
        let folder = try TemporaryFolder()
        let path = folder.path + "/conversation_summaries.db"
        let database = try SQLiteConnection(path: path, flags: 0x6) // read, write, create
        try database.execute("""
            CREATE TABLE conversation_summaries (conversation_id TEXT, title TEXT, workspace_uris TEXT, status TEXT,
                has_waiting_steps NUMERIC, last_modified_time datetime, nesting_depth INTEGER);
            INSERT INTO conversation_summaries VALUES
                ('a', 'Plan', '["file:///work/my%20shop"]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-12-30 10:00:00.5+00:00', 0),
                ('b', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 1, '2026-12-30 10:00:00.5+00:00', 0),
                ('c', 'Old', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-12-30 10:00:00.5+00:00', 0),
                ('d', 'Child', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-12-30 10:00:00.5+00:00', 1);
            """)
        let sessions = AntigravitySessions.sessions(inDatabase: path, open: ["a": 1, "b": 2, "d": 3]).sorted { $0.pid < $1.pid }
        XCTAssertEqual(sessions.map(\.sessionID), ["a", "b"])
        XCTAssertEqual(sessions.map(\.state), [.working, .needsYou])
        XCTAssertEqual(sessions.map(\.project), ["my shop", "Antigravity"])
        XCTAssertEqual(sessions[0].since, Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds("2026-12-30T10:00:00Z")!)))
    }
}

final class SessionWindowTests: XCTestCase {
    func testFindsAPaneInAnyRexSession() throws {
        func session(_ id: String, active: Int, tabs: [[String]]) -> String {
            let windows = tabs.enumerated().map { index, blocks in
                let layers = blocks.map { #"{"kind":"tiled","blocks":[{"block_id":"\#($0)"}]}"# }
                return #"{"window_id":"\#(id)\#(index)","layers":[\#(layers.joined(separator: ","))]}"#
            }
            return #"{"session_id":"\#(id)","active_window_id":"\#(id)\#(active)","windows":[\#(windows.joined(separator: ","))]}"#
        }
        let folder = try TemporaryFolder(), rex = folder.path + "/rex"
        try Data("""
            #!/bin/sh
            case "$*" in
            *" ls --json") echo '{"sessions":[{"session_id":"one"},{"session_id":"gone"},{"session_id":"two"}]}';;
            *" session inspect one --json") echo '\(session("one", active: 0, tabs: [["a"], ["b"]]))';;
            *" session inspect two --json") echo '\(session("two", active: 2, tabs: [["c", "floating"], ["d"], ["e"]]))';;
            *) echo not found >&2; exit 1;;
            esac
            """.utf8).write(to: URL(fileURLWithPath: rex))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rex)

        func place(_ block: String) -> String? {
            let session = RexTerminal(command: rex).session(of: block)
            return session.map { "\($0.session_id) \($0.steps(to: block)!)" }
        }
        XCTAssertEqual(place("a"), "one 0")
        XCTAssertEqual(place("b"), "one 1")
        XCTAssertEqual(place("floating"), "two -2")
        XCTAssertEqual(place("e"), "two 0")
        XCTAssertNil(place("closed"))
        XCTAssertNil(RexTerminal(command: folder.path + "/missing").session(of: "a"))
    }
}

final class AgentAlertTests: XCTestCase {
    private func session(_ state: AgentSession.State, since: Date?) -> AgentSession {
        AgentSession(agent: .claudeCode, sessionID: "s", pid: 1, folder: nil, title: nil, state: state, since: since)
    }

    func testAlertsOncePerWaitAndOnlyWhenItLasts() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        var alerts = AgentAlerts()
        XCTAssertEqual(alerts.update([session(.working, since: at(0))], now: at(0)).due.count, 0)
        XCTAssertEqual(alerts.update([session(.needsYou, since: at(1))], now: at(5)).due.count, 0)
        XCTAssertEqual(alerts.update([session(.needsYou, since: at(1))], now: at(12)).due.count, 1)
        XCTAssertEqual(alerts.update([session(.needsYou, since: at(1))], now: at(60)).due.count, 0)
        XCTAssertEqual(alerts.update([session(.working, since: at(61))], now: at(61)).over, ["1:s"])
        // Answered and asked again between two looks.
        XCTAssertEqual(alerts.update([session(.needsYou, since: at(70))], now: at(90)).due.count, 1)
        XCTAssertEqual(alerts.update([session(.needsYou, since: at(95))], now: at(110)).due.count, 1)
    }

    func testWhatWasWaitingBeforeLaunchIsOldNews() {
        var alerts = AgentAlerts()
        let now = Date()
        XCTAssertEqual(alerts.update([session(.needsYou, since: now.addingTimeInterval(-900))], now: now).due.count, 0)
        XCTAssertEqual(alerts.update([session(.needsYou, since: now.addingTimeInterval(-900))], now: now.addingTimeInterval(60)).due.count, 0)
    }

    func testWaitWithoutAStartIsTimedFromWhenItWasSeen() {
        var alerts = AgentAlerts()
        let now = Date()
        _ = alerts.update([], now: now)
        XCTAssertEqual(alerts.update([session(.needsYou, since: nil)], now: now).due.count, 0)
        XCTAssertEqual(alerts.update([session(.needsYou, since: nil)], now: now.addingTimeInterval(11)).due.count, 1)
    }
}
