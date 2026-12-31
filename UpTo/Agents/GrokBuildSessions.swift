import Foundation

/// Grok Build lists its open sessions in `~/.grok/active_sessions.json`. Each has a folder with
/// a log of events, which includes permission prompts.
struct GrokBuildSessions {
    private struct Active: Decodable {
        let session_id: String
        let pid: Int32
        let cwd: String?
    }
    private struct Event: Decodable {
        let ts: Moment?
        let type: String
        let phase: String?
    }
    private struct Summary: Decodable {
        let generated_title: String?
        let session_summary: String?
    }
    private struct Signals: Decodable {
        let contextTokensUsed: Int64?
        let contextWindowTokens: Int64?
    }

    struct Progress: Equatable {
        let state: AgentSession.State
        let since: Date?
    }

    private let home: String
    private var folders: [String: String] = [:]
    private var progress: [String: Cached<Progress>] = [:]

    init(home: String) { self.home = home + "/.grok" }

    mutating func sessions(of processes: [AgentProcess]) -> [AgentSession] {
        let pids = Set(processes.lazy.filter { $0.agent == .grokBuild }.map(\.pid))
        guard !pids.isEmpty, let active = Self.read([Active].self, home + "/active_sessions.json") else { return [] }
        return active.filter { pids.contains($0.pid) }.map { row in
            let folder = folder(of: row.session_id)
            let log = (folder ?? "") + "/events.jsonl"
            let now = FileStamp(path: log).flatMap { progress.value(for: log, $0) { Self.progress(inLog: log) } }
            let summary = folder.flatMap { Self.read(Summary.self, $0 + "/summary.json") }
            let signals = folder.flatMap { Self.read(Signals.self, $0 + "/signals.json") }
            return AgentSession(
                agent: .grokBuild, sessionID: row.session_id, pid: row.pid, folder: row.cwd,
                title: summary?.generated_title ?? summary?.session_summary.flatMap { $0.isEmpty ? nil : $0 },
                state: now?.state ?? .idle, since: now?.since,
                context: signals?.contextTokensUsed.map { .init(tokens: $0, limit: signals?.contextWindowTokens) }
            )
        }
    }

    /// Sessions are grouped by project, under names that can't always be derived from the path.
    private mutating func folder(of id: String) -> String? {
        if let folder = folders[id] { return folder }
        let root = home + "/sessions/"
        let project = (try? FileManager.default.contentsOfDirectory(atPath: root))?.first {
            access(root + $0 + "/" + id, F_OK) == 0
        }
        folders[id] = project.map { root + $0 + "/" + id }
        return folders[id]
    }

    private static func read<Value: Decodable>(_ type: Value.Type, _ path: String) -> Value? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func progress(inLog log: String) -> Progress? {
        var latest: (state: AgentSession.State, since: Date?)?
        var turnStart: Date?
        BackwardLines.read(log) { line in
            guard let event = line.decode(Event.self) else { return true }
            if latest == nil, let state = state(after: event) {
                latest = (state, event.ts?.date)
                return state == .working // look further back for the start of the turn
            }
            guard event.type == "turn_started" else { return true }
            turnStart = event.ts?.date
            return false
        }
        return latest.map { Progress(state: $0.state, since: $0.state == .working ? turnStart ?? $0.since : $0.since) }
    }

    /// Nil for events that say nothing about whose move it is.
    private static func state(after event: Event) -> AgentSession.State? {
        switch event.type {
        case "turn_ended": .idle
        case "permission_requested": .needsYou
        case "phase_changed": event.phase == "permission_prompt" ? .needsYou : .working
        case "turn_started", "loop_started", "first_token", "tool_started", "tool_completed", "permission_resolved": .working
        default: nil
        }
    }

    /// A date written as text, or as a number of seconds or milliseconds.
    private struct Moment: Decodable {
        let date: Date?
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let text = try? value.decode(String.self) {
                date = Timestamp.seconds(text).map { Date(timeIntervalSince1970: TimeInterval($0)) }
            } else {
                let number = try value.decode(Double.self)
                date = Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
            }
        }
    }
}
