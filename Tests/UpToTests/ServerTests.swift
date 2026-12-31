import XCTest
@testable import UpTo

final class ProcessTableTests: XCTestCase {
    func testNames() {
        XCTAssertEqual(ProcessTable.baseName("Python"), "python")
        XCTAssertEqual(ProcessTable.baseName("python3.12"), "python")
        XCTAssertEqual(ProcessTable.baseName("next-server (v15.1.0)"), "next-server")
        XCTAssertFalse(ProcessTable.isDevServer("ControlCenter"))
    }

    func testParents() {
        XCTAssertEqual(ProcessTable.withParents(getpid()).prefix(2), [getpid(), getppid()])
        XCTAssertNotNil(ProcessTable.path(of: getpid()))
    }

    func testAGroupWithAnAgentInItIsNotKilled() {
        XCTAssertTrue(ProcessTable.canTerminateGroup(of: ["npm", "sh", "node"]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: ["claude", "zsh", "node"]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: ["node", nil]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: []))
    }

    func testFindsAndStopsARealServer() async throws {
        let folder = try TemporaryFolder()
        let port = UInt16.random(in: 20_000...60_000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1"]
        server.currentDirectoryURL = URL(fileURLWithPath: folder.path)
        server.standardError = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        try server.run()
        defer { if server.isRunning { server.terminate() } }

        let scanner = ServerScanner()
        var found: DevServer?
        for _ in 0..<100 where found == nil {
            found = await scanner.servers().first { $0.port == port }
            if found == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        let info = try XCTUnwrap(found)
        XCTAssertEqual(info.projectName, (folder.path as NSString).lastPathComponent)
        XCTAssertLessThan(abs(info.startTime.timeIntervalSinceNow), 30)

        // A different start time means the pid was reused.
        ProcessTable.terminate(info.pid, startedAt: info.startTime.addingTimeInterval(-5))
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(server.isRunning)
        ProcessTable.terminate(info.pid, startedAt: info.startTime)
        server.waitUntilExit()
    }
}

final class ProcessOriginTests: XCTestCase {
    func testOnlyNamedVariablesAreRead() throws {
        var bytes = withUnsafeBytes(of: Int32(3)) { Array($0) }
        for text in ["/bin/node\0\0\0", "node\0", "\0", "server.js\0", "SECRET=1\0", "CLAUDECODE=1\0", "EMPTY=\0"] { bytes += Array(text.utf8) }
        let launch = try XCTUnwrap(bytes.withUnsafeBytes { ProcessTable.launch(from: $0, variables: ["CLAUDECODE"]) })
        XCTAssertEqual(launch.arguments, ["node", "", "server.js"])
        XCTAssertEqual(launch.environment, ["CLAUDECODE": "1"])
    }

    func testAgents() {
        XCTAssertNil(ProcessOrigin(environment: [:]))
        XCTAssertEqual(ProcessOrigin(environment: ["OPENCODE": "1"]), ProcessOrigin(agent: .openCode))
        XCTAssertEqual(ProcessOrigin(environment: ["CLAUDECODE": "1", "CLAUDE_PID": "42"]), ProcessOrigin(agent: .claudeCode, pid: 42))
        // Codex started by Claude Code
        XCTAssertEqual(ProcessOrigin(environment: ["CLAUDECODE": "1", "CLAUDE_PID": "42", "CODEX_THREAD_ID": "t"]), ProcessOrigin(agent: .codex))
    }

    func testAnAgentThatMayStillWantTheServerIsNotGone() {
        let start = Date(timeIntervalSince1970: 1000)
        func codex(startedAt seconds: TimeInterval) -> AgentProcess {
            AgentProcess(agent: .codex, pid: 7, startedAt: Date(timeIntervalSince1970: seconds), hasTerminal: true)
        }
        let origin = ProcessOrigin(agent: .codex)
        XCTAssertFalse(origin.isGone(since: start, running: [codex(startedAt: 900)]))
        XCTAssertTrue(origin.isGone(since: start, running: [codex(startedAt: 1100)]))
        XCTAssertTrue(origin.isGone(since: start, running: []))

        let session = ProcessOrigin(agent: .claudeCode, pid: 42)
        XCTAssertFalse(session.isGone(since: start, running: []) { _ in Date(timeIntervalSince1970: 900) })
        XCTAssertTrue(session.isGone(since: start, running: []) { _ in Date(timeIntervalSince1970: 1100) }) // the pid was reused
        XCTAssertTrue(session.isGone(since: start, running: []) { _ in nil })
    }

    func testProcessNames() {
        func agent(_ name: String, _ arguments: String...) -> AgentKind? { AgentProcess.agent(named: name) { arguments } }
        XCTAssertEqual(agent("claude"), .claudeCode)
        XCTAssertNil(agent("Claude"), "the desktop app")
        XCTAssertEqual(agent("node", "node", "/opt/homebrew/bin/codex"), .codex)
        XCTAssertNil(agent("node", "node", "server.js", "codex"))
        XCTAssertEqual(agent("agent", "/Users/a/.grok/bin/agent"), .grokBuild)
        XCTAssertNil(agent("agent", "agent"))
        XCTAssertEqual(agent("node", "/Users/a/.local/bin/agent", "--use-system-ca", "/Users/a/.local/share/cursor-agent/versions/1/index.js"), .cursor)
        XCTAssertEqual(agent("node", "node", "--no-warnings=DEP0040", "/opt/homebrew/bin/gemini", "chat"), .geminiCLI)
        XCTAssertEqual(agent("node", "pi", ""), .pi, "it renames itself")
    }

    func testServerWhoseAgentQuit() async throws {
        let folder = try TemporaryFolder()
        let port = UInt16.random(in: 20_000...60_000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1"]
        server.currentDirectoryURL = URL(fileURLWithPath: folder.path)
        server.environment = ["CLAUDECODE": "1", "CLAUDE_PID": "999999"]
        server.standardError = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }

        let scanner = ServerScanner()
        var found: DevServer?
        for _ in 0..<100 where found == nil {
            found = await scanner.servers().first { $0.port == port }
            if found == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        XCTAssertEqual(found?.startedBy, .claudeCode)
        XCTAssertEqual(found?.isLeftBehind, true)
    }
}

final class GitBranchReaderTests: XCTestCase {
    func testSubfolderAndWorktree() throws {
        let folder = try TemporaryFolder()
        let files = FileManager.default
        try files.createDirectory(atPath: folder.path + "/repo/.git/worktrees/w", withIntermediateDirectories: true)
        try files.createDirectory(atPath: folder.path + "/repo/apps/web", withIntermediateDirectories: true)
        try files.createDirectory(atPath: folder.path + "/w", withIntermediateDirectories: true)
        func write(_ text: String, _ path: String) throws {
            try Data(text.utf8).write(to: URL(fileURLWithPath: folder.path + path))
        }
        try write("ref: refs/heads/feat/usage\n", "/repo/.git/HEAD")
        try write("0123456789abcdef\n", "/repo/.git/worktrees/w/HEAD")
        try write("gitdir: \(folder.path)/repo/.git/worktrees/w\n", "/w/.git")
        XCTAssertEqual(GitBranchReader.branch(at: folder.path + "/repo/apps/web"), "feat/usage")
        XCTAssertEqual(GitBranchReader.branch(at: folder.path + "/w"), "0123456")
    }
}
