import Foundation

/// The coding agents whose local session records UpTo can read.
/// Raw values are stored in the index, so never renumber them.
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

/// Token counts with the same meaning for every agent. The four parts never overlap,
/// whatever the agent's own format does (Codex and Grok report cached tokens inside input).
struct TokenCounts: Equatable, Sendable {
    var input: Int64 = 0
    var cacheWrite: Int64 = 0
    var cacheRead: Int64 = 0
    var output: Int64 = 0

    /// Input the model had not seen before, whether or not it was then cached.
    var newInput: Int64 { input + cacheWrite }

    /// The headline number: new work. Cache reads are the same context sent again on every
    /// request. They are 90% or more of raw volume and would hide everything else.
    var headline: Int64 { newInput + output }

    var isZero: Bool { input == 0 && cacheWrite == 0 && cacheRead == 0 && output == 0 }

    static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: a.input + b.input,
            cacheWrite: a.cacheWrite + b.cacheWrite,
            cacheRead: a.cacheRead + b.cacheRead,
            output: a.output + b.output
        )
    }

    static func += (a: inout TokenCounts, b: TokenCounts) { a = a + b }
}

/// One model response. `key` identifies the response, not the line it was read from, so
/// reading the same response twice can never count it twice.
struct UsageEvent: Equatable, Sendable {
    let key: Int64
    let agent: AgentKind
    let session: Int64
    let timestamp: Int64
    let tokens: TokenCounts
}

/// One bar of a chart: an hour or a day.
struct UsageBucket: Equatable, Sendable, Identifiable {
    let start: Date
    var tokens = TokenCounts()
    var id: Date { start }
}

/// Everything the Usage tab shows for one agent.
struct AgentUsage: Equatable, Sendable, Identifiable {
    let agent: AgentKind
    /// One bucket per local day, oldest first, ending today. Days without activity are present.
    let days: [UsageBucket]
    /// One bucket per hour of today.
    let hours: [UsageBucket]
    /// When each session was last active, newest first.
    let sessionsLastActive: [Date]

    var id: Int { agent.id }

    func buckets(in range: UsageRange) -> [UsageBucket] {
        range.days == 1 ? hours : Array(days.suffix(range.days))
    }

    func totals(in range: UsageRange) -> TokenCounts {
        days.suffix(range.days).reduce(TokenCounts()) { $0 + $1.tokens }
    }

    func sessionCount(in range: UsageRange) -> Int {
        guard let start = days.suffix(range.days).first?.start else { return 0 }
        return sessionsLastActive.prefix { $0 >= start }.count
    }
}

struct UsageRange: Hashable, Sendable {
    let days: Int

    var label: String { days == 1 ? "Today" : "\(days)d" }

    static let options = [1, 3, 7, 15, 30].map(UsageRange.init(days:))
    static let longest = 30
}
