/// 64-bit FNV-1a. Swift's `Hasher` is seeded per launch, so it can't make keys that are
/// stored on disk.
enum StableHash {
    static func of(_ parts: String...) -> Int64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for part in parts {
            for byte in part.utf8 { mix(&hash, byte) }
            mix(&hash, 0xff) // never occurs in UTF-8, so ("ab", "c") and ("a", "bc") differ
        }
        return Int64(bitPattern: hash)
    }

    static func of(bytes: UnsafeRawBufferPointer) -> Int64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { mix(&hash, byte) }
        return Int64(bitPattern: hash)
    }

    @inline(__always)
    private static func mix(_ hash: inout UInt64, _ byte: UInt8) {
        hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
    }
}
