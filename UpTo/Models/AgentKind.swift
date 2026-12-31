/// The coding agents UpTo knows, in display order.
/// Raw values are stored in the usage index, so never renumber them.
enum AgentKind: Int, CaseIterable, Identifiable, Sendable {
    case claudeCode = 1
    case codex = 2
    case antigravity = 3
    case grokBuild = 4
    case openCode = 5
    case copilot = 6
    case geminiCLI = 7
    case pi = 8
    // These two keep no token counts on this Mac, so they never appear under Usage.
    case cursor = 9
    case amp = 10

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .grokBuild: "Grok Build"
        case .openCode: "OpenCode"
        case .copilot: "Copilot CLI"
        case .geminiCLI: "Gemini CLI"
        case .pi: "Pi"
        case .cursor: "Cursor CLI"
        case .amp: "Amp"
        }
    }
}
