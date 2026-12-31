import Foundation

/// The Antigravity CLI holds a file named after each conversation it has open. What it is doing
/// is in a database of summaries, which is not cleaned up when the CLI crashes.
struct AntigravitySessions {
    private let home: String

    init(home: String) { self.home = home + "/.gemini/antigravity-cli" }

    func sessions(of processes: [AgentProcess]) -> [AgentSession] {
        var open: [String: Int32] = [:]
        for process in processes where process.agent == .antigravity {
            for path in ProcessTable.openFiles(of: process.pid) {
                if let id = conversation(ofFile: path) { open[id] = process.pid }
            }
        }
        guard !open.isEmpty else { return [] }
        return Self.sessions(inDatabase: home + "/conversation_summaries.db", open: open)
    }

    /// `presence/<id>.lock` or `conversations/<id>.db`.
    private func conversation(ofFile path: String) -> String? {
        guard path.hasPrefix(home + "/presence/") || path.hasPrefix(home + "/conversations/") else { return nil }
        let name = String((path as NSString).lastPathComponent.prefix(36))
        return UUID(uuidString: name) == nil ? nil : name
    }

    static func sessions(inDatabase path: String, open: [String: Int32]) -> [AgentSession] {
        guard let database = try? SQLiteConnection(readOnly: path) else { return [] }
        return open.compactMap { id, pid in
            var session: AgentSession?
            try? database.run("""
                SELECT title, workspace_uris, status, has_waiting_steps, last_modified_time
                FROM conversation_summaries WHERE conversation_id = ?1 AND coalesce(nesting_depth, 0) = 0
                """, [.text(id)]) { row in
                    let folders = try? JSONDecoder().decode([String].self, from: Data(row.text(1).utf8))
                    session = AgentSession(
                        agent: .antigravity, sessionID: id, pid: pid,
                        folder: folders?.first.flatMap(URL.init(string:))?.path,
                        title: row.text(0).isEmpty ? nil : row.text(0),
                        state: row.integer(3) != 0 ? .needsYou : row.text(2).hasSuffix("_IDLE") ? .idle : .working,
                        since: Timestamp.seconds(row.text(4)).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                    )
                }
            return session
        }
    }
}
