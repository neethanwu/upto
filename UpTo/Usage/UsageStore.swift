import Foundation
import SQLite3

/// How far a file has been read, and what it looked like at that moment.
struct ReadCursor: Equatable {
    var inode: Int64
    var size: Int64
    var modified: Int64
    var offset: Int64
    /// Hash of the bytes just before `offset`; see `FileSource.fingerprint`.
    var fingerprint: Int64
}

/// The on-disk index: one row per model response, plus a cursor per file.
///
/// Two rules make the counts exact, and `formal/UsageIndex.tla` checks them:
/// 1. Responses merge by key, keeping the largest value of each count. Merging the same
///    record twice, or records in any order, gives the same result.
/// 2. A cursor is saved in the same transaction as the responses read up to it.
final class UsageStore {
    private let database: SQLiteConnection

    /// Raise this when stored data must be rebuilt. The index is only a cache.
    private static let schemaVersion: Int64 = 2

    init(path: String) throws {
        database = try SQLiteConnection(path: path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        try database.execute("PRAGMA journal_mode = WAL")
        try database.execute("PRAGMA synchronous = NORMAL")
        try database.execute("PRAGMA cache_size = -1024")

        var version: Int64 = 0
        try database.run("PRAGMA user_version") { version = $0.integer(0) }
        if version != Self.schemaVersion {
            try database.transaction {
                try database.execute("""
                    DROP TABLE IF EXISTS responses;
                    DROP TABLE IF EXISTS files;
                    DROP TABLE IF EXISTS compactions;
                    DROP TABLE IF EXISTS limits;
                    CREATE TABLE responses (
                        key INTEGER PRIMARY KEY,
                        agent INTEGER NOT NULL,
                        session INTEGER NOT NULL,
                        time INTEGER NOT NULL,
                        input INTEGER NOT NULL,
                        cache_write INTEGER NOT NULL,
                        cache_read INTEGER NOT NULL,
                        output INTEGER NOT NULL
                    );
                    CREATE INDEX responses_by_time ON responses (time);
                    CREATE TABLE files (
                        path TEXT PRIMARY KEY,
                        inode INTEGER NOT NULL,
                        size INTEGER NOT NULL,
                        modified INTEGER NOT NULL,
                        offset INTEGER NOT NULL,
                        fingerprint INTEGER NOT NULL
                    ) WITHOUT ROWID;
                    CREATE TABLE compactions (
                        time INTEGER PRIMARY KEY,
                        tokens INTEGER NOT NULL
                    );
                    CREATE TABLE limits (
                        agent INTEGER PRIMARY KEY,
                        time INTEGER NOT NULL,
                        json TEXT NOT NULL
                    );
                    PRAGMA user_version = \(Self.schemaVersion);
                    """)
            }
        }
    }

    func cursors() throws -> [String: ReadCursor] {
        var cursors: [String: ReadCursor] = [:]
        try database.run("SELECT path, inode, size, modified, offset, fingerprint FROM files") { row in
            cursors[row.text(0)] = ReadCursor(
                inode: row.integer(1), size: row.integer(2), modified: row.integer(3),
                offset: row.integer(4), fingerprint: row.integer(5)
            )
        }
        return cursors
    }

    /// Saves records and the cursor that covers them, or neither. Each kind of record merges
    /// in a way that doesn't depend on the order files are read in, or how often.
    func commit(_ records: SessionRecords, path: String, cursor: ReadCursor) throws {
        try database.transaction {
            for event in records.responses {
                try database.run("""
                    INSERT INTO responses VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                    ON CONFLICT (key) DO UPDATE SET
                        time = min(time, excluded.time),
                        input = max(input, excluded.input),
                        cache_write = max(cache_write, excluded.cache_write),
                        cache_read = max(cache_read, excluded.cache_read),
                        output = max(output, excluded.output)
                    """, [
                        .integer(event.key), .integer(Int64(event.agent.rawValue)), .integer(event.session),
                        .integer(event.timestamp), .integer(event.tokens.input), .integer(event.tokens.cacheWrite),
                        .integer(event.tokens.cacheRead), .integer(event.tokens.output),
                    ])
            }
            for compaction in records.compactions {
                try database.run("""
                    INSERT INTO compactions VALUES (?1, ?2)
                    ON CONFLICT (time) DO UPDATE SET tokens = max(tokens, excluded.tokens)
                    """, [.integer(compaction.timestamp), .integer(compaction.tokens)])
            }
            if let report = records.limits { try save(report) }
            try database.run("INSERT OR REPLACE INTO files VALUES (?1, ?2, ?3, ?4, ?5, ?6)", [
                .text(path), .integer(cursor.inode), .integer(cursor.size), .integer(cursor.modified),
                .integer(cursor.offset), .integer(cursor.fingerprint),
            ])
        }
    }

    /// Keeps the newest report of each agent, in whatever order they arrive.
    func save(_ report: LimitReport) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try database.run("""
            INSERT INTO limits VALUES (?1, ?2, ?3)
            ON CONFLICT (agent) DO UPDATE SET time = excluded.time, json = excluded.json
            WHERE (excluded.time, excluded.json) > (time, json)
            """, [
                .integer(Int64(report.agent.rawValue)), .integer(report.timestamp),
                .text(String(decoding: try encoder.encode(report.limits), as: UTF8.self)),
            ])
    }

    /// The size at which Claude Code has to compact. It compacts earlier when it finds a quiet
    /// moment, so of the past week's compactions the largest comes closest to the real limit.
    func compactionSize(now: Date = Date()) throws -> Int64? {
        var size: Int64 = 0
        let weekAgo = Int64(now.timeIntervalSince1970) - 7 * 86_400
        try database.run("SELECT max(tokens) FROM compactions WHERE time >= ?1", [.integer(weekAgo)]) { size = $0.integer(0) }
        return size > 0 ? size : nil
    }

    /// Drops responses too old to be shown, and cursors of files that are gone or too old to
    /// be read again.
    func prune(before cutoff: Int64, keeping livePaths: Set<String>) throws {
        let stale = try cursors().keys.filter { !livePaths.contains($0) }
        try database.transaction {
            try database.run("DELETE FROM responses WHERE time < ?1", [.integer(cutoff)])
            try database.run("DELETE FROM compactions WHERE time < ?1", [.integer(cutoff)])
            for path in stale { try database.run("DELETE FROM files WHERE path = ?1", [.text(path)]) }
        }
    }

    /// Totals per local day and per hour of today, for each of `agents`.
    func usage(for agents: [AgentKind], now: Date = Date(), calendar: Calendar = .current) throws -> [AgentUsage] {
        let today = calendar.startOfDay(for: now)
        let dayStarts = (0..<UsageRange.longest).reversed().map {
            calendar.date(byAdding: .day, value: -$0, to: today)!
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let hourStarts = Array(stride(from: today, to: tomorrow, by: 3600)) // 23 or 25 when clocks change
        let first = Int64(dayStarts[0].timeIntervalSince1970)

        var days: [AgentKind: [UsageBucket]] = [:]
        var hours: [AgentKind: [UsageBucket]] = [:]
        var sessions: [AgentKind: [Date]] = [:]
        for agent in agents {
            days[agent] = dayStarts.map { UsageBucket(start: $0) }
            hours[agent] = hourStarts.map { UsageBucket(start: $0) }
        }

        // Every time zone is offset from UTC by a multiple of 15 minutes, so quarter hours
        // always fall entirely inside one local hour and one local day.
        try database.run("""
            SELECT agent, time / 900 * 900, sum(input), sum(cache_write), sum(cache_read), sum(output)
            FROM responses WHERE time >= ?1 GROUP BY 1, 2
            """, [.integer(first)]) { row in
                guard let agent = AgentKind(rawValue: Int(row.integer(0))), days[agent] != nil else { return }
                let date = Date(timeIntervalSince1970: TimeInterval(row.integer(1)))
                let tokens = TokenCounts(
                    input: row.integer(2), cacheWrite: row.integer(3), cacheRead: row.integer(4), output: row.integer(5)
                )
                if let day = dayStarts.lastIndex(where: { $0 <= date }) { days[agent]![day].tokens += tokens }
                if date >= today, let hour = hourStarts.lastIndex(where: { $0 <= date }) {
                    hours[agent]![hour].tokens += tokens
                }
            }

        try database.run("""
            SELECT agent, max(time) AS last FROM responses WHERE time >= ?1 GROUP BY agent, session ORDER BY last DESC
            """, [.integer(first)]) { row in
                guard let agent = AgentKind(rawValue: Int(row.integer(0))) else { return }
                sessions[agent, default: []].append(Date(timeIntervalSince1970: TimeInterval(row.integer(1))))
            }

        var limits: [AgentKind: [UsageLimit]] = [:]
        try database.run("SELECT agent, json FROM limits") { row in
            guard let agent = AgentKind(rawValue: Int(row.integer(0))) else { return }
            // Once a limit has started again, the old figure means nothing.
            limits[agent] = try? JSONDecoder().decode([UsageLimit].self, from: Data(row.text(1).utf8))
                .filter { $0.resetsAt.map { $0 > now } ?? true }
        }
        return agents.map {
            AgentUsage(
                agent: $0, days: days[$0]!, hours: hours[$0]!, sessionsLastActive: sessions[$0] ?? [],
                limits: limits[$0] ?? []
            )
        }
    }
}
