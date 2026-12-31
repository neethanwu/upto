import Foundation

// One parser per agent. Each turns a record into a `UsageEvent` with non-overlapping token
// counts and a key naming the model response, or returns nil if the record isn't usage.

/// Claude Code: `~/.claude/projects/<project>/<session>.jsonl`, and one file per subagent in
/// `<session>/subagents/`. A response is written once per content block with the same usage
/// each time, so lines must be merged by message id.
enum ClaudeCodeParser {
    private struct Record: Decodable {
        struct Message: Decodable {
            let id: String?
            let usage: Usage?
        }
        struct Usage: Decodable {
            let input_tokens: Int64?
            let cache_creation_input_tokens: Int64?
            let cache_read_input_tokens: Int64?
            let output_tokens: Int64?
        }
        let type: String
        let timestamp: String
        let sessionId: String?
        let requestId: String?
        let message: Message
    }

    static func event(from line: UnsafeRawBufferPointer) -> UsageEvent? {
        // Most lines are of other types, and some are megabytes long. Only decode candidates.
        if line.hasPrefix("{\"type\":\""), !line.hasPrefix("{\"type\":\"assistant\"") { return nil }
        guard line.contains("\"type\":\"assistant\""), line.contains("\"usage\":"),
              let record = line.decode(Record.self), record.type == "assistant",
              let id = record.message.id, let usage = record.message.usage,
              let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }

        let tokens = TokenCounts(
            input: usage.input_tokens ?? 0,
            cacheWrite: usage.cache_creation_input_tokens ?? 0,
            cacheRead: usage.cache_read_input_tokens ?? 0,
            output: usage.output_tokens ?? 0
        )
        guard !tokens.isZero else { return nil }
        return UsageEvent(
            key: StableHash.of("claude", id, record.requestId ?? ""),
            agent: .claudeCode,
            session: StableHash.of("claude", record.sessionId ?? ""),
            timestamp: timestamp,
            tokens: tokens
        )
    }

    static func compaction(from line: UnsafeRawBufferPointer) -> Compaction? {
        struct Record: Decodable {
            struct Metadata: Decodable {
                let trigger: String
                let preTokens: Int64
            }
            let timestamp: String
            let compactMetadata: Metadata
        }
        guard UnsafeRawBufferPointer(rebasing: line.prefix(1000)).contains("\"subtype\":\"compact_boundary\""),
              let record = line.decode(Record.self), record.compactMetadata.trigger == "auto",
              let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }
        return Compaction(timestamp: timestamp, tokens: record.compactMetadata.preTokens)
    }
}

/// Codex: `~/.codex/sessions/<y>/<m>/<d>/rollout-*.jsonl`, compressed to `.jsonl.zst` later.
/// Only `token_usage_record` is read. The neighbouring `token_count` events repeat themselves,
/// and forks and subagents start with a copy of their parent's running total.
enum CodexParser {
    private struct Record: Decodable {
        struct Payload: Decodable {
            let thread_id: String
            let session_id: String?
            let response_id: String
            let usage: Usage
        }
        struct Usage: Decodable {
            let input_tokens: Int64
            let cached_input_tokens: Int64?
            let cache_write_input_tokens: Int64?
            let output_tokens: Int64
        }
        let timestamp: String
        let payload: Payload
    }

    static func event(from line: UnsafeRawBufferPointer) -> UsageEvent? {
        let start = UnsafeRawBufferPointer(rebasing: line.prefix(200))
        guard start.contains("\"type\":\"token_usage_record\""),
              let record = line.decode(Record.self),
              let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }

        // `input_tokens` is the whole prompt; the two cache figures are parts of it.
        let usage = record.payload.usage
        let cacheRead = min(usage.cached_input_tokens ?? 0, usage.input_tokens)
        let cacheWrite = min(usage.cache_write_input_tokens ?? 0, usage.input_tokens - cacheRead)
        return UsageEvent(
            key: StableHash.of("codex", record.payload.response_id),
            agent: .codex,
            session: StableHash.of("codex", record.payload.session_id ?? record.payload.thread_id),
            timestamp: timestamp,
            tokens: TokenCounts(
                input: usage.input_tokens - cacheRead - cacheWrite,
                cacheWrite: cacheWrite,
                cacheRead: cacheRead,
                output: usage.output_tokens
            )
        )
    }

    static func mayReportLimits(_ line: UnsafeRawBufferPointer) -> Bool {
        UnsafeRawBufferPointer(rebasing: line.prefix(200)).contains("\"type\":\"token_count\"")
            && line.contains("\"rate_limits\":{")
            // Some models have a limit of their own, under another name.
            && (line.contains("\"limit_id\":\"codex\"") || !line.contains("\"limit_id\":\""))
    }

    static func limits(from line: Data) -> LimitReport? {
        struct Record: Decodable {
            struct Payload: Decodable { let rate_limits: Limits }
            struct Limits: Decodable {
                let primary: Limit?
                let secondary: Limit?
            }
            struct Limit: Decodable {
                let used_percent: Double
                let window_minutes: Int
                let resets_at: Double
            }
            let timestamp: String
            let payload: Payload
        }
        guard let record = try? JSONDecoder().decode(Record.self, from: line),
              let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }
        let limits = [record.payload.rate_limits.primary, record.payload.rate_limits.secondary].compactMap { $0 }
        return LimitReport(agent: .codex, timestamp: timestamp, limits: limits.map {
            UsageLimit(
                used: $0.used_percent / 100, minutes: $0.window_minutes,
                resetsAt: Date(timeIntervalSince1970: $0.resets_at)
            )
        }.sorted { $0.minutes < $1.minutes })
    }
}

/// Grok Build: `usage.json` in a session's folder lists finished turns.
enum GrokBuildParser {
    private struct Usage: Decodable {
        let inputTokens: Int64?
        let outputTokens: Int64?
        let cachedReadTokens: Int64?
        let cacheCreationTokens: Int64?

        /// `inputTokens` is the whole prompt; the two cache figures are parts of it.
        var tokens: TokenCounts {
            let input = inputTokens ?? 0
            let cacheRead = min(cachedReadTokens ?? 0, input)
            let cacheWrite = min(cacheCreationTokens ?? 0, input - cacheRead)
            return TokenCounts(
                input: input - cacheRead - cacheWrite,
                cacheWrite: cacheWrite,
                cacheRead: cacheRead,
                output: outputTokens ?? 0
            )
        }
    }

    private struct Ledger: Decodable {
        struct Turn: Decodable {
            let turnId: String?
            let turnNumber: Int?
            let endedAt: String?
            let usage: Usage

            private enum Keys: CodingKey { case turnId, turnNumber, endedAt }

            init(from decoder: Decoder) throws {
                let keys = try decoder.container(keyedBy: Keys.self)
                turnId = try? keys.decode(String.self, forKey: .turnId)
                turnNumber = try? keys.decode(Int.self, forKey: .turnNumber)
                endedAt = try? keys.decode(String.self, forKey: .endedAt)
                usage = try Usage(from: decoder)
            }
        }
        let sessionId: String?
        let turns: [Turn]
    }

    /// `usage.json`. Forked sessions repeat their parent's turns under the same turn id.
    static func events(fromLedger data: Data, sessionID: String) -> [UsageEvent] {
        guard let ledger = try? JSONDecoder().decode(Ledger.self, from: data) else { return [] }
        let session = ledger.sessionId ?? sessionID
        return ledger.turns.compactMap { turn in
            guard let ended = turn.endedAt.flatMap(Timestamp.seconds), !turn.usage.tokens.isZero,
                  let id = turn.turnId ?? turn.turnNumber.map({ "\(session)#\($0)" })
            else { return nil }
            return UsageEvent(
                key: StableHash.of("grok", id),
                agent: .grokBuild,
                session: StableHash.of("grok", session),
                timestamp: ended,
                tokens: turn.usage.tokens
            )
        }
    }

    /// A subagent's turns are already included in its parent's figures.
    static func isSubagent(sessionFolder: String) -> Bool {
        struct Summary: Decodable { let session_kind: String? }
        guard let data = FileManager.default.contents(atPath: sessionFolder + "/summary.json"),
              let summary = try? JSONDecoder().decode(Summary.self, from: data)
        else { return false }
        return summary.session_kind == "subagent"
    }
}

/// Copilot CLI: `~/.copilot/session-state/<session>/events.jsonl`, one record per request.
enum CopilotParser {
    private struct Record: Decodable {
        struct Payload: Decodable { let usage: Usage }
        struct Usage: Decodable {
            let inputTokens: Int64?
            let outputTokens: Int64?
            let cacheReadTokens: Int64?
            let cacheWriteTokens: Int64?
        }
        let id: String
        let timestamp: String
        let data: Payload
    }

    static func event(from line: UnsafeRawBufferPointer, session: String) -> UsageEvent? {
        guard line.contains("\"session.usage_record\""), let record = line.decode(Record.self),
              let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }
        // `inputTokens` is the whole prompt; the two cache figures are parts of it.
        let usage = record.data.usage
        let input = usage.inputTokens ?? 0
        let cacheRead = min(usage.cacheReadTokens ?? 0, input)
        let cacheWrite = min(usage.cacheWriteTokens ?? 0, input - cacheRead)
        let tokens = TokenCounts(
            input: input - cacheRead - cacheWrite, cacheWrite: cacheWrite, cacheRead: cacheRead,
            output: usage.outputTokens ?? 0
        )
        guard !tokens.isZero else { return nil }
        return UsageEvent(
            key: StableHash.of("copilot", session, record.id), agent: .copilot,
            session: StableHash.of("copilot", session), timestamp: timestamp, tokens: tokens
        )
    }
}

/// Gemini CLI: `~/.gemini/tmp/<project>/chats/`, a line per message, or in older versions one
/// JSON document per session. A message is written again when more is known about it.
enum GeminiCLIParser {
    private struct Message: Decodable {
        struct Tokens: Decodable {
            let input: Int64?
            let cached: Int64?
            let output: Int64?
            let thoughts: Int64?
            let tool: Int64?
        }
        let id: String?
        let timestamp: String?
        let tokens: Tokens?
    }

    static func event(from line: UnsafeRawBufferPointer, session: String) -> UsageEvent? {
        guard line.contains("\"tokens\":") else { return nil }
        return line.decode(Message.self).flatMap { event(from: $0, session: session) }
    }

    static func events(fromDocument data: Data, session: String) -> [UsageEvent] {
        struct Document: Decodable { let messages: [Message] }
        let document = try? JSONDecoder().decode(Document.self, from: data)
        return document?.messages.compactMap { event(from: $0, session: session) } ?? []
    }

    private static func event(from message: Message, session: String) -> UsageEvent? {
        guard let id = message.id, let usage = message.tokens,
              let timestamp = message.timestamp.flatMap(Timestamp.seconds)
        else { return nil }
        // `input` is the whole prompt including what was cached. Thoughts and the prompts of
        // tools are counted apart from the rest.
        let input = usage.input ?? 0
        let cacheRead = min(usage.cached ?? 0, input)
        let tokens = TokenCounts(
            input: input - cacheRead + (usage.tool ?? 0), cacheRead: cacheRead,
            output: (usage.output ?? 0) + (usage.thoughts ?? 0)
        )
        guard !tokens.isZero else { return nil }
        return UsageEvent(
            key: StableHash.of("gemini", id), agent: .geminiCLI,
            session: StableHash.of("gemini", session), timestamp: timestamp, tokens: tokens
        )
    }
}

/// Pi: `~/.pi/agent/sessions/<project>/<session>.jsonl`. The figures don't overlap. A forked
/// session starts with a copy of its parent's records, under the same ids and times.
enum PiParser {
    private struct Record: Decodable {
        struct Message: Decodable { let usage: Usage? }
        struct Usage: Decodable {
            let input: Int64?
            let output: Int64?
            let cacheRead: Int64?
            let cacheWrite: Int64?
        }
        let id: String
        let timestamp: String
        let message: Message?
        /// On summaries, which are requests of their own.
        let usage: Usage?
    }

    static func event(from line: UnsafeRawBufferPointer, session: String) -> UsageEvent? {
        guard line.contains("\"usage\":"), let record = line.decode(Record.self),
              let usage = record.message?.usage ?? record.usage, let timestamp = Timestamp.seconds(record.timestamp)
        else { return nil }
        let tokens = TokenCounts(
            input: usage.input ?? 0, cacheWrite: usage.cacheWrite ?? 0, cacheRead: usage.cacheRead ?? 0,
            output: usage.output ?? 0
        )
        guard !tokens.isZero else { return nil }
        return UsageEvent(
            key: StableHash.of("pi", record.id, record.timestamp), agent: .pi,
            session: StableHash.of("pi", session), timestamp: timestamp, tokens: tokens
        )
    }
}

/// ISO 8601 to seconds since 1970. `ISO8601DateFormatter` is far slower, and this runs on
/// every record of the first index.
enum Timestamp {
    static func seconds(_ text: String) -> Int64? {
        var text = text
        return text.withUTF8 { utf8 -> Int64? in
            func number(_ start: Int, _ length: Int) -> Int64? {
                var value: Int64 = 0
                for index in start..<(start + length) {
                    guard index < utf8.count, utf8[index] >= 48, utf8[index] <= 57 else { return nil }
                    value = value * 10 + Int64(utf8[index] - 48)
                }
                return value
            }
            guard utf8.count >= 20,
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
                  let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  (1...12).contains(month), (1...31).contains(day)
            else { return nil }

            var zone = 19
            if utf8[zone] == UInt8(ascii: ".") {
                zone += 1
                while zone < utf8.count, utf8[zone] >= 48, utf8[zone] <= 57 { zone += 1 }
            }
            guard zone < utf8.count else { return nil }
            var offset: Int64 = 0
            switch utf8[zone] {
            case UInt8(ascii: "Z"): break
            case UInt8(ascii: "+"), UInt8(ascii: "-"):
                guard let hours = number(zone + 1, 2), let minutes = number(zone + 4, 2) else { return nil }
                offset = (hours * 3600 + minutes * 60) * (utf8[zone] == UInt8(ascii: "-") ? -1 : 1)
            default: return nil
            }

            // Days since 1970-01-01 in the Gregorian calendar, with years starting in March.
            let shifted = month <= 2 ? year - 1 : year
            let era = shifted / 400
            let yearOfEra = shifted - era * 400
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            let days = era * 146_097 + dayOfEra - 719_468
            return days * 86_400 + hour * 3600 + minute * 60 + second - offset
        }
    }
}
