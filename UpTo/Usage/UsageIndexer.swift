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

    /// What the index holds now, without reading any session files.
    func currentUsage() throws -> [AgentUsage] {
        try store().usage(for: files.installedAgents())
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
        // The first index and large archives need big buffers. The allocator keeps freed ones for
        // reuse, which would hold on to about 100 MB until the next launch.
        if totalBytes > Self.bytesPerCommit { malloc_zone_pressure_relief(nil, 0) }
        return try currentUsage()
    }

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
            try readLines(file, saved, cutoff, store, ClaudeCodeParser.event)
        case .codexLines:
            try readLines(file, saved, cutoff, store, CodexParser.event)

        case .codexArchive:
            // Archives never change, so there is no position to resume from.
            var events: [UsageEvent] = []
            defer { try? store.commit(events, path: file.path, cursor: cursor) }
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
            try store.commit(events.filter { $0.timestamp >= cutoff }, path: file.path, cursor: cursor)

        case .antigravityDatabase:
            let events = try AntigravityReader.events(path: file.path)
            cursor.offset = 0
            try store.commit(events.filter { $0.timestamp >= cutoff }, path: file.path, cursor: cursor)
        }
    }

    private func readLines(
        _ file: SessionFile, _ saved: ReadCursor?, _ cutoff: Int64, _ store: UsageStore,
        _ parse: (UnsafeRawBufferPointer) -> UsageEvent?
    ) throws {
        var start: Int64 = 0
        if let saved, saved.inode == file.inode, saved.offset <= file.size,
           saved.fingerprint == FileSource.fingerprint(path: file.path, endingAt: saved.offset) {
            start = saved.offset
        }

        let lines = LineStream(source: try FileSource(path: file.path, offset: start), returnsUnterminatedTail: false)
        var events: [UsageEvent] = []
        var committed: Int64 = 0

        func commit(finished: Bool) throws {
            let offset = start + lines.consumed
            // Until the whole file is read, keep the cursor different from what is on disk, so
            // the next scan comes back to this file.
            let cursor = ReadCursor(
                inode: file.inode, size: finished ? file.size : -1, modified: file.modified, offset: offset,
                fingerprint: FileSource.fingerprint(path: file.path, endingAt: offset)
            )
            try store.commit(events, path: file.path, cursor: cursor)
            events.removeAll(keepingCapacity: true)
            committed = lines.consumed
        }

        while let line = try lines.next() {
            autoreleasepool {
                if let event = parse(line), event.timestamp >= cutoff { events.append(event) }
            }
            if lines.consumed - committed >= Self.bytesPerCommit { try commit(finished: false) }
        }
        try commit(finished: true)
    }
}
