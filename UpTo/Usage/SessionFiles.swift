import Darwin
import Foundation

/// A file that may hold usage records.
struct SessionFile {
    enum Format {
        case claudeLines, codexLines, codexArchive, grokLedger, antigravityDatabase
        case openCodeDatabase, copilotLines, geminiLines, geminiDocument, piLines
    }

    let path: String
    let format: Format
    let inode: Int64
    let size: Int64
    /// Nanoseconds since 1970.
    let modified: Int64

    /// Without the folder and the extension.
    var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

/// Finds the session files of every supported agent.
struct SessionFiles {
    let home: String

    static let current = SessionFiles(home: FileManager.default.homeDirectoryForCurrentUser.path)

    private var claude: [String] { [home + "/.claude/projects", home + "/.config/claude/projects"] }
    private var codex: [String] { [home + "/.codex/sessions", home + "/.codex/archived_sessions"] }
    private var grok: [String] { [home + "/.grok/sessions", home + "/.grok/agent-host/sessions"] }
    private var antigravity: [String] {
        [home + "/.gemini/antigravity-cli/conversations", home + "/.gemini/antigravity/conversations"]
    }

    /// Files modified since `cutoff`, most recent first, so today's numbers are ready first.
    func modified(since cutoff: Date) -> [SessionFile] {
        let oldest = Int64(cutoff.timeIntervalSince1970) * 1_000_000_000
        var files: [SessionFile] = []

        func add(_ path: String, _ format: SessionFile.Format, _ info: stat) {
            let file = SessionFile(
                path: path, format: format,
                inode: Int64(bitPattern: UInt64(info.st_ino)), size: Int64(info.st_size), modified: info.modified
            )
            if file.modified >= oldest { files.append(file) }
        }

        /// New rows land in a database's write-ahead log first; the main file changes later.
        func addDatabase(_ path: String, _ format: SessionFile.Format, _ info: stat) {
            var info = info
            var log = stat()
            if stat(path + "-wal", &log) == 0, log.st_size > 0 {
                info.st_size += log.st_size
                if log.modified > info.modified { info.st_mtimespec = log.st_mtimespec }
            }
            add(path, format, info)
        }

        for root in claude {
            Self.walk(root) { path, info in
                if path.hasSuffix(".jsonl") { add(path, .claudeLines, info) }
            }
        }
        for root in codex {
            Self.walk(root) { path, info in
                if path.hasSuffix(".jsonl") { add(path, .codexLines, info) }
                if path.hasSuffix(".jsonl.zst") { add(path, .codexArchive, info) }
            }
        }
        for root in grok {
            Self.walk(root) { path, info in
                guard path.hasSuffix("/usage.json") else { return }
                let folder = (path as NSString).deletingLastPathComponent
                if !GrokBuildParser.isSubagent(sessionFolder: folder) { add(path, .grokLedger, info) }
            }
        }
        for root in antigravity {
            Self.walk(root) { path, info in
                if path.hasSuffix(".db") { addDatabase(path, .antigravityDatabase, info) }
            }
        }
        // Release channels have a file each. Their folder also holds copies of whole projects.
        let openCode = home + "/.local/share/opencode"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: openCode)) ?? []
        where name.hasPrefix("opencode") && name.hasSuffix(".db") {
            var info = stat()
            if stat(openCode + "/" + name, &info) == 0 { addDatabase(openCode + "/" + name, .openCodeDatabase, info) }
        }
        Self.walk(home + "/.copilot/session-state") { path, info in
            if path.hasSuffix("/events.jsonl") { add(path, .copilotLines, info) }
        }
        Self.walk(home + "/.gemini/tmp") { path, info in
            guard path.contains("/chats/") else { return }
            if path.hasSuffix(".jsonl") { add(path, .geminiLines, info) }
            if path.hasSuffix(".json") { add(path, .geminiDocument, info) }
        }
        Self.walk(home + "/.pi/agent/sessions") { path, info in
            if path.hasSuffix(".jsonl") { add(path, .piLines, info) }
        }
        return files.sorted { $0.modified > $1.modified }
    }

    /// Agents with a session from after `cutoff`, even if nothing was used in it.
    func agentsOpened(since cutoff: Date) -> Set<AgentKind> {
        let roots: [AgentKind: [String]] = [.claudeCode: claude, .codex: codex, .antigravity: antigravity, .grokBuild: grok]
        return Set(roots.filter { _, folders in
            folders.contains { folder in
                let inside = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                return inside.contains { name in
                    var info = stat()
                    return !name.hasPrefix(".") && stat(folder + "/" + name, &info) == 0
                        && TimeInterval(info.st_mtimespec.tv_sec) >= cutoff.timeIntervalSince1970
                }
            }
        }.keys)
    }

    private static func walk(_ root: String, _ visit: (String, stat) -> Void) {
        var roots: [UnsafeMutablePointer<CChar>?] = [strdup(root), nil]
        defer { free(roots[0]) }
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(tree) }
        while let entry = fts_read(tree) {
            guard Int32(entry.pointee.fts_info) == FTS_F, let info = entry.pointee.fts_statp else { continue }
            visit(String(cString: entry.pointee.fts_path), info.pointee)
        }
    }
}

private extension stat {
    var modified: Int64 { Int64(st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st_mtimespec.tv_nsec) }
}
