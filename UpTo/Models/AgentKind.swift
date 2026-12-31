/// The coding agents UpTo knows.
/// Raw values are stored in the usage index, so never renumber them.
enum AgentKind: Int, CaseIterable, Identifiable, Sendable {
    case claudeCode = 1
    case codex = 2
    case antigravity = 3
    case grokBuild = 4

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .grokBuild: "Grok Build"
        }
    }
}
