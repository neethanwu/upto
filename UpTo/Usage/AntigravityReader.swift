import Foundation
import SQLite3

/// Antigravity keeps each conversation in its own SQLite file. A model response is a step of
/// type 15 whose `metadata` is a protobuf message:
///
///     1        started at { 1: seconds }
///     9        usage { 2: new input, 3: output, 5: cached input, 11: response id }
///
/// The format is undocumented. These fields were checked against `gen_metadata`, where the
/// same usage appears a second time: both agreed on every response.
enum AntigravityReader {
    static func events(path: String) throws -> [UsageEvent] {
        let conversation = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let database = try open(path)
        var events: [UsageEvent] = []
        try database.run("SELECT idx, metadata FROM steps WHERE step_type = 15") { row in
            if let event = event(
                metadata: row.blob(1), conversation: conversation, step: row.integer(0)
            ) {
                events.append(event)
            }
        }
        return events
    }

    static func event(metadata: UnsafeRawBufferPointer, conversation: String, step: Int64) -> UsageEvent? {
        var timestamp: Int64?
        var tokens = TokenCounts()
        var responseID: String?

        for field in ProtobufFields(metadata) {
            switch (field.number, field.value) {
            case (1, .bytes(let time)):
                for part in ProtobufFields(time) {
                    if part.number == 1, case .varint(let seconds) = part.value { timestamp = Int64(clamping: seconds) }
                }
            case (9, .bytes(let usage)):
                for part in ProtobufFields(usage) {
                    switch (part.number, part.value) {
                    case (2, .varint(let count)): tokens.input = Int64(clamping: count)
                    case (3, .varint(let count)): tokens.output = Int64(clamping: count)
                    case (5, .varint(let count)): tokens.cacheRead = Int64(clamping: count)
                    case (11, .bytes(let id)): responseID = String(decoding: id, as: UTF8.self)
                    default: break
                    }
                }
            default: break
            }
        }

        guard let timestamp, !tokens.isZero else { return nil }
        return UsageEvent(
            key: responseID.map { StableHash.of("antigravity", $0) }
                ?? StableHash.of("antigravity", conversation, String(step)),
            agent: .antigravity,
            session: StableHash.of("antigravity", conversation),
            timestamp: timestamp,
            tokens: tokens
        )
    }

    /// A read-only connection to a WAL database still creates `-wal` and `-shm` files next to
    /// it. Those are another app's files, so when no WAL is in use, open the database as
    /// immutable, which leaves nothing behind.
    private static func open(_ path: String) throws -> SQLiteConnection {
        let walSize = (try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? Int) ?? 0
        var uri = URLComponents()
        uri.scheme = "file"
        uri.path = path
        uri.queryItems = [walSize > 0 ? URLQueryItem(name: "mode", value: "ro") : URLQueryItem(name: "immutable", value: "1")]
        return try SQLiteConnection(path: uri.string ?? path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI)
    }
}

/// Walks the top-level fields of a protobuf message. Stops at the first malformed byte.
struct ProtobufFields: Sequence, IteratorProtocol {
    enum Value {
        case varint(UInt64)
        case bytes(UnsafeRawBufferPointer)
        case fixed
    }

    private let data: UnsafeRawBufferPointer
    private var position = 0

    init(_ data: UnsafeRawBufferPointer) { self.data = data }

    mutating func next() -> (number: UInt64, value: Value)? {
        guard position < data.count, let tag = varint(), tag >> 3 != 0 else { return nil }
        switch tag & 7 {
        case 0: return varint().map { (tag >> 3, .varint($0)) }
        case 1: return skip(8).map { _ in (tag >> 3, .fixed) }
        case 2:
            guard let length = varint(), length <= UInt64(data.count) else { return nil }
            return skip(Int(length)).map { (tag >> 3, .bytes(UnsafeRawBufferPointer(rebasing: data[$0]))) }
        case 5: return skip(4).map { _ in (tag >> 3, .fixed) }
        default: return nil
        }
    }

    private mutating func varint() -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while position < data.count, shift < 64 {
            let byte = data[position]
            position += 1
            value |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }

    private mutating func skip(_ length: Int) -> Range<Int>? {
        guard length <= data.count - position else { return nil }
        defer { position += length }
        return position..<(position + length)
    }
}
