import XCTest
@testable import UpTo

final class ProcessTableTests: XCTestCase {
    func testNames() {
        XCTAssertEqual(ProcessTable.baseName("Python"), "python")
        XCTAssertEqual(ProcessTable.baseName("python3.12"), "python")
        XCTAssertEqual(ProcessTable.baseName("next-server (v15.1.0)"), "next-server")
        XCTAssertFalse(ProcessTable.isDevServer("ControlCenter"))
    }

    func testAGroupWithAnAgentInItIsNotKilled() {
        XCTAssertTrue(ProcessTable.canTerminateGroup(of: ["npm", "sh", "node"]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: ["claude", "zsh", "node"]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: ["node", nil]))
        XCTAssertFalse(ProcessTable.canTerminateGroup(of: []))
    }

    func testFindsAndStopsARealServer() throws {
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

        var found: ProcessTable.Listener?
        for _ in 0..<100 where found == nil {
            found = ProcessTable.listeners().first { $0.port == port }
            if found == nil { usleep(50_000) }
        }
        let info = DevServer(try XCTUnwrap(found))
        XCTAssertEqual(info.projectName, (folder.path as NSString).lastPathComponent)
        XCTAssertLessThan(abs(info.startTime.timeIntervalSinceNow), 30)

        // A different start time means the pid was reused.
        ProcessTable.terminate(info.pid, startedAt: info.startTime.addingTimeInterval(-5))
        usleep(200_000)
        XCTAssertTrue(server.isRunning)
        ProcessTable.terminate(info.pid, startedAt: info.startTime)
        server.waitUntilExit()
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
