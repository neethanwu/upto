import Foundation

/// The agent a process was started by, judged by variables agents set for the commands they run.
struct ProcessOrigin: Equatable, Sendable {
    let agent: AgentKind
    /// The process of the very session, if the agent says.
    var pid: Int32?

    init(agent: AgentKind, pid: Int32? = nil) {
        self.agent = agent
        self.pid = pid
    }

    /// Variables that only one agent sets. An agent started by another inherits the other's, so
    /// the ones more often started by hand come last.
    private static let marks: [(variable: String, agent: AgentKind)] = [
        ("CODEX_THREAD_ID", .codex),
        ("ANTIGRAVITY_CONVERSATION_ID", .antigravity),
        ("GROK_SESSION_ID", .grokBuild),
        ("CLAUDECODE", .claudeCode),
    ]
    private static let claudePid = "CLAUDE_PID"

    /// The only variables that are ever looked at.
    static let variables = Set(marks.map(\.variable) + [claudePid])

    init?(environment: [String: String]) {
        guard let mark = Self.marks.first(where: { environment[$0.variable] != nil }) else { return nil }
        agent = mark.agent
        pid = agent == .claudeCode ? environment[Self.claudePid].flatMap { Int32($0) } : nil
    }

    static func of(_ pid: Int32) -> ProcessOrigin? {
        ProcessTable.launch(of: pid, variables: variables).flatMap { ProcessOrigin(environment: $0.environment) }
    }

    /// Whether the agent is certainly gone. An agent that was already running when the process
    /// began could be the one that started it.
    func isGone(since start: Date, running: [AgentProcess], startTime: (Int32) -> Date? = ProcessTable.startTime) -> Bool {
        if let pid { return startTime(pid).map { $0 > start } ?? true }
        return !running.contains { $0.agent == agent && $0.startedAt <= start }
    }
}
