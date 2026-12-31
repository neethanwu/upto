import Foundation

/// Finds every open agent session and what it is doing. Remembers what it read, so a look at
/// agents that have done nothing since the last one costs next to nothing.
actor AgentWatcher {
    private let queue = DispatchSerialQueue(label: "com.upto.agents", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var claudeCode: ClaudeCodeSessions
    private var codex: CodexSessions
    private var grokBuild: GrokBuildSessions
    private let antigravity: AntigravitySessions
    private let ownFolder: String

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        claudeCode = ClaudeCodeSessions(home: home)
        codex = CodexSessions(home: home)
        grokBuild = GrokBuildSessions(home: home)
        antigravity = AntigravitySessions(home: home)
        ownFolder = AgentCommand.folder(home: home)
    }

    /// `withContext` also reads how full the sessions are, for which Claude Code's logs have to
    /// be opened. `claudeLimit` is the size at which Claude Code compacts.
    func sessions(withContext: Bool, claudeLimit: Int64?) -> [AgentSession] {
        autoreleasepool {
            let processes = AgentProcess.running()
            var sessions = claudeCode.sessions(withContext: withContext, fullAt: claudeLimit)
            sessions += codex.sessions(of: processes)
            sessions += grokBuild.sessions(of: processes)
            sessions += antigravity.sessions(of: processes)

            sessions.removeAll { $0.folder == ownFolder } // started by upto to ask for the limits

            // An agent whose records can't be read is still worth showing.
            let known = Set(sessions.map(\.pid))
            for process in processes where process.hasTerminal && !known.contains(process.pid) {
                sessions.append(AgentSession(
                    agent: process.agent, sessionID: "pid \(process.pid)", pid: process.pid,
                    folder: ProcessTable.workingDirectory(of: process.pid), title: nil,
                    state: .unknown, since: process.startedAt
                ))
            }
            return sessions
        }
    }
}
