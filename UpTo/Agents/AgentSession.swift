import Foundation

/// A conversation with a coding agent that is open right now.
struct AgentSession: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Can't go on without an answer from the user.
        case needsYou
        case working
        case idle
        /// Open, but this agent doesn't record what it is doing.
        case unknown
    }

    /// How much of the conversation the model has to read each time.
    struct Context: Equatable, Sendable {
        let tokens: Int64
        /// Where the agent has to compact the conversation, if that is known.
        let limit: Int64?

        /// Nil without a limit to compare with.
        var fraction: Double? {
            guard let limit, limit > 0, tokens <= limit else { return nil }
            return Double(tokens) / Double(limit)
        }

        var isNearlyFull: Bool { (fraction ?? 0) >= 0.85 }
    }

    let agent: AgentKind
    /// Unique among the sessions of one agent.
    let sessionID: String
    let pid: Int32
    let folder: String?
    let title: String?
    let state: State
    /// When `state` began.
    let since: Date?
    var context: Context?

    var id: String { "\(agent.rawValue):\(sessionID)" }
    var project: String { folder.map { ($0 as NSString).lastPathComponent } ?? agent.name }
}
