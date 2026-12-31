import Foundation

/// A coding agent running on this Mac.
struct AgentProcess: Equatable, Sendable {
    let agent: AgentKind
    let pid: Int32
    let startedAt: Date
    /// Someone is, or was, typing into it, as opposed to a helper another app started.
    let hasTerminal: Bool

    static func running() -> [AgentProcess] {
        let agents: [Int32: AgentKind] = ProcessTable.allProcesses().reduce(into: [:]) { agents, pid in
            guard let name = ProcessTable.name(of: pid) else { return }
            agents[pid] = agent(named: name, arguments: { ProcessTable.launch(of: pid)?.arguments ?? [] })
        }
        return agents.compactMap { pid, agent in
            guard let facts = ProcessTable.facts(of: pid), agents[facts.parent] != agent else { return nil }
            return AgentProcess(agent: agent, pid: pid, startedAt: facts.startedAt, hasTerminal: facts.hasTerminal)
        }
        .sorted { ($0.startedAt, $0.pid) < ($1.startedAt, $1.pid) }
    }

    /// `arguments` is only asked for when the name alone doesn't tell: agents written in
    /// JavaScript run as "node" or "bun", and Grok Build also calls itself "agent".
    static func agent(named name: String, arguments: () -> [String]) -> AgentKind? {
        if let agent = commands[name] { return agent }
        guard ["node", "bun", "agent"].contains(name) else { return nil }
        for argument in arguments().prefix(2) {
            if argument.contains("/.grok/") { return .grokBuild }
            let command = ((argument as NSString).lastPathComponent as NSString).deletingPathExtension
            if let agent = commands[command] { return agent }
        }
        return nil
    }

    private static let commands: [String: AgentKind] = [
        "claude": .claudeCode,
        "codex": .codex,
        "agy": .antigravity,
        "grok": .grokBuild,
    ]
}
