import Foundation

/// Keeps the index up to date with the agents' session files, reading only what is new.
/// An actor on its own low-priority queue: scans can't overlap, and never block the UI.
actor UsageIndexer {
    private let queue = DispatchSerialQueue(label: "com.upto.usage-index", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let files: SessionFiles
    private let indexPath: String
    private var openStore: UsageStore?

    /// A little more than the longest range, so no time zone can push a day out of it.
    private static let retention: TimeInterval = TimeInterval(UsageRange.longest + 2) * 86_400
    /// Save progress at least this often, so quitting during a long first index loses little.
    private static let bytesPerCommit: Int64 = 64 << 20

    init(files: SessionFiles = .current, indexPath: String = UsageIndexer.prepareDefaultLocation()) {
        self.files = files
        self.indexPath = indexPath
    }

    static func prepareDefaultLocation() -> String {
        let folder = FileManager.default.homeDirectoryForCurrentUser.path + "/.upto/cache"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: folder + "/claude-code.json") // what 0.3 and earlier kept
        return folder + "/usage.sqlite"
    }

    /// What the index holds now, without reading any session files. Leaves out agents that
    /// haven't been used lately.
    func currentUsage() throws -> [AgentUsage] {
        let opened = files.agentsOpened(since: Date().addingTimeInterval(-TimeInterval(UsageRange.longest) * 86_400))
        return try store().usage(for: AgentKind.allCases).filter { !$0.sessionsLastActive.isEmpty || opened.contains($0.agent) }
    }

    /// Notes what an agent said about its plan. Returns the usage with it.
    func add(_ report: LimitReport) throws -> [AgentUsage] {
        try store().save(report)
        return try currentUsage()
    }

    /// Reads everything new. `onProgress` gets the fraction done and, about once a second,
    /// the usage so far.
    func scan(onProgress: @Sendable (Double, [AgentUsage]?) -> Void = { _, _ in }) throws -> [AgentUsage] {
        let store = try store()
        let cutoff = Date().addingTimeInterval(-Self.retention)
        let found = files.modified(since: cutoff)
        let cursors = try store.cursors()
        let changed = found.filter { file in
            cursors[file.path].map {
                $0.inode != file.inode || $0.size != file.size || $0.modified != file.modified
            } ?? true
        }

        let totalBytes = changed.reduce(0) { $0 + max($1.size - (cursors[$1.path]?.offset ?? 0), 1) }
        var doneBytes: Int64 = 0
        var lastReport = Date()
        for file in changed {
            let saved = cursors[file.path]
            autoreleasepool {
                // One unreadable file must not stop the others. It is tried again when it changes.
                do {
                    try read(file, saved: saved, cutoff: Int64(cutoff.timeIntervalSince1970), into: store)
                } catch {
                    NSLog("upto: skipped a session file: \(error)")
                }
            }
            doneBytes += max(file.size - (saved?.offset ?? 0), 1)
            if -lastReport.timeIntervalSinceNow > 1 {
                lastReport = Date()
                onProgress(Double(doneBytes) / Double(totalBytes), try? currentUsage())
            }
        }

        if !changed.isEmpty || cursors.count != found.count {
            try store.prune(before: Int64(cutoff.timeIntervalSince1970), keeping: Set(found.map(\.path)))
        }
        return try currentUsage()
    }

    func claudeCompactionSize() -> Int64? { (try? store().compactionSize()).flatMap { $0 } }

    private func store() throws -> UsageStore {
        if let openStore { return openStore }
        let store: UsageStore
        do {
            store = try UsageStore(path: indexPath)
        } catch {
            // The index can always be rebuilt, so a damaged one is replaced.
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: indexPath + suffix) }
            store = try UsageStore(path: indexPath)
        }
        openStore = store
        return store
    }

    private func read(_ file: SessionFile, saved: ReadCursor?, cutoff: Int64, into store: UsageStore) throws {
        var cursor = ReadCursor(
            inode: file.inode, size: file.size, modified: file.modified, offset: file.size, fingerprint: 0
        )

        switch file.format {
        case .claudeLines:
            try readLines(file, saved, cutoff, store, ClaudeCodeParser.event, compaction: ClaudeCodeParser.compaction)
        case .codexLines:
            try readLines(file, saved, cutoff, store, CodexParser.event, mayReportLimits: CodexParser.mayReportLimits, limits: CodexParser.limits)

        case .codexArchive:
            // Archives never change, so there is no position to resume from.
            var events: [UsageEvent] = []
            defer { try? store.commit(SessionRecords(responses: events), path: file.path, cursor: cursor) }
            let lines = LineStream(source: try ZstdSource(path: file.path), returnsUnterminatedTail: true)
            while let line = try lines.next() {
                autoreleasepool {
                    if let event = CodexParser.event(from: line), event.timestamp >= cutoff { events.append(event) }
                }
            }

        case .grokLedger:
            let session = ((file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let data = try Data(contentsOf: URL(fileURLWithPath: file.path))
            let events = GrokBuildParser.events(fromLedger: data, sessionID: session)
            try store.commit(SessionRecords(responses: events.filter { $0.timestamp >= cutoff }), path: file.path, cursor: cursor)

        case .antigravityDatabase:
            let events = try AntigravityReader.events(path: file.path)
            cursor.offset = 0
            try store.commit(SessionRecords(responses: events.filter { $0.timestamp >= cutoff }), path: file.path, cursor: cursor)

        case .openCodeDatabase:
            let events = try OpenCodeReader.events(path: file.path, since: cutoff)
            cursor.offset = 0
            try store.commit(SessionRecords(responses: events), path: file.path, cursor: cursor)

        case .copilotLines:
            let session = ((file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            try readLines(file, saved, cutoff, store, { CopilotParser.event(from: $0, session: session) })

        case .geminiLines:
            try readLines(file, saved, cutoff, store, { GeminiCLIParser.event(from: $0, session: file.name) })

        case .geminiDocument:
            let data = try Data(contentsOf: URL(fileURLWithPath: file.path))
            let events = GeminiCLIParser.events(fromDocument: data, session: file.name)
            try store.commit(SessionRecords(responses: events.filter { $0.timestamp >= cutoff }), path: file.path, cursor: cursor)

        case .piLines:
            try readLines(file, saved, cutoff, store, { PiParser.event(from: $0, session: file.name) })
        }
    }

    private func readLines(
        _ file: SessionFile, _ saved: ReadCursor?, _ cutoff: Int64, _ store: UsageStore,
        _ response: (UnsafeRawBufferPointer) -> UsageEvent?,
        compaction: (UnsafeRawBufferPointer) -> Compaction? = { _ in nil },
        mayReportLimits: (UnsafeRawBufferPointer) -> Bool = { _ in false },
        limits: (Data) -> LimitReport? = { _ in nil }
    ) throws {
        var start: Int64 = 0
        if let saved, saved.inode == file.inode, saved.offset <= file.size,
           saved.fingerprint == FileSource.fingerprint(path: file.path, endingAt: saved.offset) {
            start = saved.offset
        }

        let lines = LineStream(source: try FileSource(path: file.path, offset: start), returnsUnterminatedTail: false)
        var records = SessionRecords()
        var limitsLine: Data? // reported after every request, but only the last one counts
        var committed: Int64 = 0

        func commit(finished: Bool) throws {
            let offset = start + lines.consumed
            // Until the whole file is read, keep the cursor different from what is on disk, so
            // the next scan comes back to this file.
            let cursor = ReadCursor(
                inode: file.inode, size: finished ? file.size : -1, modified: file.modified, offset: offset,
                fingerprint: FileSource.fingerprint(path: file.path, endingAt: offset)
            )
            records.limits = limitsLine.flatMap(limits)
            try store.commit(records, path: file.path, cursor: cursor)
            records = SessionRecords()
            limitsLine = nil
            committed = lines.consumed
        }

        while let line = try lines.next() {
            autoreleasepool {
                if let event = response(line) {
                    if event.timestamp >= cutoff { records.responses.append(event) }
                } else if let compaction = compaction(line) {
                    records.compactions.append(compaction)
                } else if mayReportLimits(line) {
                    limitsLine = Data(line)
                }
            }
            if lines.consumed - committed >= Self.bytesPerCommit { try commit(finished: false) }
        }
        try commit(finished: true)
    }
}
