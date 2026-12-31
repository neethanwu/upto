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
    /// JavaScript run as "node" or "bun", and two of them also call themselves "agent".
    static func agent(named name: String, arguments: () -> [String]) -> AgentKind? {
        if let agent = commands[name] { return agent }
        guard ["node", "bun", "agent"].contains(name) else { return nil }
        // What it was started as, and the script it runs, which may follow some options for node.
        let arguments = arguments()
        let script = arguments.dropFirst().first { !$0.hasPrefix("-") }
        for argument in [arguments.first, script].compactMap({ $0 }) {
            if argument.contains("/.grok/") { return .grokBuild }
            if argument.contains("/cursor-agent/") { return .cursor }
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
        "opencode": .openCode,
        "copilot": .copilot,
        "gemini": .geminiCLI,
        "pi": .pi,
        "cursor-agent": .cursor,
        "amp": .amp,
    ]
}
