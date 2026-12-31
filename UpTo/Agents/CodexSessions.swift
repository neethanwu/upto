import Foundation

/// Codex keeps the log of every open conversation open, so the files its processes hold are the
/// conversations going on now. The end of each log tells what is happening in it.
///
/// Codex doesn't log approval prompts, so a conversation waiting for one looks like it is
/// working. Questions it asks through `request_user_input` are logged.
struct CodexSessions {
    struct Progress: Equatable {
        var isWorking = false
        var since: Date?
        /// The question that has no answer yet.
        var question: String?
        var askedAt: Date?
        var context: AgentSession.Context?
        /// Up to where the log has been read.
        var end: Int64 = 0
    }

    struct Opening {
        let folder: String?
        let isSubagent: Bool
    }

    private let home: String
    private var progress: [String: Cached<Progress>] = [:]
    private var openings: [String: Opening] = [:]
    private var titles: [String: Cached<String>] = [:]

    init(home: String) { self.home = home + "/.codex" }

    mutating func sessions(of processes: [AgentProcess]) -> [AgentSession] {
        var found: [AgentSession] = []
        for process in processes where process.agent == .codex {
            let logs = Set(ProcessTable.openFiles(of: process.pid).filter {
                $0.hasPrefix(home + "/sessions/") && $0.hasSuffix(".jsonl")
            })
            for log in logs {
                guard let stamp = FileStamp(path: log) else { continue }
                if openings[log] == nil { openings[log] = Self.opening(of: log) }
                guard let opening = openings[log], !opening.isSubagent else { continue }

                let last = progress[log]?.value
                let now = progress.value(for: log, stamp) { Self.progress(inLog: log, size: stamp.size, after: last) } ?? Progress()
                let id = String(((log as NSString).lastPathComponent as NSString).deletingPathExtension.suffix(36))
                found.append(AgentSession(
                    agent: .codex, sessionID: id, pid: process.pid, folder: opening.folder, title: title(of: id, stamp),
                    state: now.question != nil ? .needsYou : now.isWorking ? .working : .idle,
                    since: now.askedAt ?? now.since, context: now.context
                ))
            }
        }
        return found
    }

    /// The first line says where the conversation takes place and whether another one started it.
    static func opening(of log: String) -> Opening? {
        struct Record: Decodable {
            struct Payload: Decodable {
                let cwd: String?
                let isSubagent: Bool
                private enum Keys: CodingKey { case cwd, source }
                init(from decoder: Decoder) throws {
                    let keys = try decoder.container(keyedBy: Keys.self)
                    cwd = try? keys.decode(String.self, forKey: .cwd)
                    // "cli" or "vscode", or for a subagent an object naming its parent.
                    let source = try? keys.decode([String: Ignored].self, forKey: .source)
                    isSubagent = source?["subagent"] != nil
                }
            }
            let payload: Payload
        }
        guard let source = try? FileSource(path: log, offset: 0) else { return nil }
        let lines = LineStream(source: source, returnsUnterminatedTail: false)
        return withExtendedLifetime(lines) { // the line is part of its buffer
            (try? lines.next())?.decode(Record.self).map {
                Opening(folder: $0.payload.cwd, isSubagent: $0.payload.isSubagent)
            }
        }
    }

    // MARK: - Progress

    /// Reads back to the last event that settles the state, or to where the previous look ended.
    static func progress(inLog log: String, size: Int64, after previous: Progress? = nil) -> Progress {
        let known = previous.flatMap { $0.end <= size ? $0 : nil } // a shorter log was rewritten
        var now = known ?? Progress()
        var answered: Set<String> = []
        var question: (id: String, at: Date?)?
        var context: AgentSession.Context?
        var turn: (isWorking: Bool, since: Date?)?
        var searched = 0

        let end = BackwardLines.read(log, from: known?.end ?? 0) { line in
            searched += line.count
            let head = UnsafeRawBufferPointer(rebasing: line.prefix(300))
            if turn == nil {
                if head.contains("\"type\":\"task_started\"") {
                    turn = (true, date(of: line))
                } else if head.contains("\"type\":\"task_complete\"") || head.contains("\"type\":\"turn_aborted\"") {
                    turn = (false, date(of: line))
                } else if head.contains("_call_output\"") {
                    if let id = line.decode(Call.self)?.payload.call_id { answered.insert(id) }
                } else if question == nil, head.contains("\"name\":\"request_user_input\""),
                          let id = line.decode(Call.self)?.payload.call_id, !answered.contains(id) {
                    question = (id, date(of: line))
                }
            }
            if context == nil, head.contains("\"type\":\"token_count\"") { context = line.decode(TokenCount.self)?.context }
            return (turn == nil || context == nil) && searched < 64 << 20
        }

        now.end = end ?? 0
        if let context { now.context = context }
        if let turn {
            now.isWorking = turn.isWorking
            now.since = turn.since
        }
        if let question {
            now.question = question.id
            now.askedAt = question.at
        } else if turn != nil || now.question.map(answered.contains) == true {
            now.question = nil
            now.askedAt = nil
        }
        return now
    }

    private struct Call: Decodable {
        struct Payload: Decodable { let call_id: String? }
        let payload: Payload
    }

    private struct TokenCount: Decodable {
        struct Payload: Decodable { let info: Info? }
        struct Info: Decodable {
            let last_token_usage: Usage?
            let model_context_window: Int64?
        }
        struct Usage: Decodable { let total_tokens: Int64? }
        let payload: Payload

        var context: AgentSession.Context? {
            payload.info?.last_token_usage?.total_tokens.map {
                AgentSession.Context(tokens: $0, limit: payload.info?.model_context_window)
            }
        }
    }

    private static func date(of line: UnsafeRawBufferPointer) -> Date? {
        struct Stamp: Decodable { let timestamp: String }
        return line.decode(Stamp.self).flatMap { Timestamp.seconds($0.timestamp) }.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    // MARK: - Titles

    /// Titles are in a database whose name carries a version number.
    private mutating func title(of id: String, _ stamp: FileStamp) -> String? {
        let home = home
        return titles.value(for: id, stamp) {
            let databases = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []).filter {
                $0.hasPrefix("state_") && $0.hasSuffix(".sqlite")
            }
            guard let newest = databases.max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
                  let database = try? SQLiteConnection(readOnly: home + "/" + newest)
            else { return nil }
            var title: String?
            try? database.run("SELECT coalesce(nullif(name, ''), title) FROM threads WHERE id = ?1", [.text(id)]) {
                title = $0.text(0)
            }
            // Until Codex has thought of a title, this is the whole first message.
            return title.flatMap { $0.split(whereSeparator: \.isNewline).first }.map { String($0.prefix(120)) }
        }
    }
}

/// Decodes from anything, for values whose shape doesn't matter.
struct Ignored: Decodable {
    init(from decoder: Decoder) {}
}
