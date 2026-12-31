import Foundation

/// OpenCode keeps all sessions in one SQLite file, with a JSON document per message: in the
/// table `message`, or `session_message` in version 2.
enum OpenCodeReader {
    static func events(path: String, since cutoff: Int64) throws -> [UsageEvent] {
        let database = try SQLiteConnection(readOnly: path)
        var tables: Set<String> = []
        try database.run("SELECT name FROM sqlite_master WHERE type = 'table'") { tables.insert($0.text(0)) }

        var events: [UsageEvent] = []
        for (table, isResponse) in [
            ("message", "json_extract(data, '$.role') = 'assistant'"),
            ("session_message", "type = 'assistant'"),
        ] where tables.contains(table) {
            // Only finished responses: their times and figures don't change any more.
            try database.run("""
                SELECT session_id, json_extract(data, '$.time.created'), json_extract(data, '$.time.completed'),
                    json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.cache.write'),
                    json_extract(data, '$.tokens.cache.read'),
                    json_extract(data, '$.tokens.output'), json_extract(data, '$.tokens.reasoning')
                FROM \(table)
                WHERE \(isResponse) AND json_extract(data, '$.time.completed') >= ?1
                """, [.integer(cutoff * 1000)]) { row in
                    let tokens = TokenCounts(
                        input: row.integer(3), cacheWrite: row.integer(4), cacheRead: row.integer(5),
                        output: row.integer(6) + row.integer(7)
                    )
                    guard !tokens.isZero else { return }
                    events.append(UsageEvent(
                        // A forked session holds copies of its parent's messages under new ids,
                        // but with the same times.
                        key: StableHash.of("opencode", String(row.integer(1)), String(row.integer(2))),
                        agent: .openCode,
                        session: StableHash.of("opencode", row.text(0)),
                        timestamp: row.integer(2) / 1000,
                        tokens: tokens
                    ))
                }
        }
        return events
    }
}
