import Foundation

/// Claude Code writes what each open session is doing to `~/.claude/sessions/<pid>.json`.
/// `status` is "busy", "idle", or "waiting" while a question or a permission prompt is open.
struct ClaudeCodeSessions {
    private struct Record: Decodable {
        let pid: Int32
        let sessionId: String
        let cwd: String?
        let name: String?
        let nameSource: String?
        let status: String?
        let statusUpdatedAt: Double?
        let startedAt: Double?
    }

    private let roots: [String]
    private var records: [String: Cached<Record>] = [:]
    private var contexts: [String: Cached<AgentSession.Context>] = [:]
    private var transcripts: [String: String] = [:]

    init(home: String) { roots = [home + "/.claude", home + "/.config/claude"] }

    mutating func sessions(withContext: Bool, fullAt limit: Int64?) -> [AgentSession] {
        var found: [AgentSession] = []
        for root in roots {
            let folder = root + "/sessions"
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".json") {
                guard let stamp = FileStamp(path: folder + "/" + file),
                      let record = records.value(for: folder + "/" + file, stamp, make: { Self.read(folder + "/" + file) }),
                      Self.isRunning(record)
                else { continue }
                var session = AgentSession(
                    agent: .claudeCode, sessionID: record.sessionId, pid: record.pid, folder: record.cwd,
                    // A derived name only repeats the folder.
                    title: record.nameSource == "derived" ? nil : record.name,
                    state: Self.state(record.status),
                    since: (record.statusUpdatedAt ?? record.startedAt).map { Date(timeIntervalSince1970: $0 / 1000) }
                )
                if withContext { session.context = context(of: record, root: root, limit: limit) }
                found.append(session)
            }
        }
        return found
    }

    private static func read(_ path: String) -> Record? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    static func state(_ status: String?) -> AgentSession.State {
        switch status {
        case "busy": .working
        case "waiting": .needsYou
        case "idle": .idle
        default: .unknown
        }
    }

    /// A crash leaves the file behind, and its pid may since belong to something else.
    private static func isRunning(_ record: Record) -> Bool {
        guard let started = ProcessTable.startTime(of: record.pid) else { return false }
        return record.startedAt.map { started.timeIntervalSince1970 <= $0 / 1000 + 1 } ?? true
    }

    // MARK: - Context

    private mutating func context(of record: Record, root: String, limit: Int64?) -> AgentSession.Context? {
        guard let path = transcript(of: record, root: root), let stamp = FileStamp(path: path) else { return nil }
        let used = contexts.value(for: path, stamp) { Self.context(inTranscript: path) }
        return used.map { AgentSession.Context(tokens: $0.tokens, limit: limit) }
    }

    private mutating func transcript(of record: Record, root: String) -> String? {
        if let path = transcripts[record.sessionId] { return path }
        let projects = root + "/projects/"
        let file = "/" + record.sessionId + ".jsonl"
        let usual = String((record.cwd ?? "").map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        // A session that moved to another folder stays with the project it began in.
        let folder = access(projects + usual + file, F_OK) == 0
            ? usual
            : (try? FileManager.default.contentsOfDirectory(atPath: projects))?.first { access(projects + $0 + file, F_OK) == 0 }
        guard let folder else { return nil }
        transcripts[record.sessionId] = projects + folder + file
        return transcripts[record.sessionId]
    }

    /// The last request's size, or what a later compaction left of it.
    static func context(inTranscript path: String) -> AgentSession.Context? {
        struct Compaction: Decodable {
            struct Metadata: Decodable { let postTokens: Int64? }
            let compactMetadata: Metadata
        }
        var tokens: Int64?
        var searched = 0
        BackwardLines.read(path) { line in
            searched += line.count
            if line.contains("\"subtype\":\"compact_boundary\"") {
                tokens = line.decode(Compaction.self)?.compactMetadata.postTokens
            } else if !line.contains("\"isSidechain\":true"), let event = ClaudeCodeParser.event(from: line) {
                tokens = event.tokens.input + event.tokens.cacheWrite + event.tokens.cacheRead + event.tokens.output
            }
            return tokens == nil && searched < 16 << 20
        }
        return tokens.map { AgentSession.Context(tokens: $0, limit: nil) }
    }
}
