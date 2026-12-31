import Darwin

/// Enough to tell whether a file changed since it was last read.
struct FileStamp: Equatable {
    let size: Int64
    let modified: Int64

    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        size = Int64(info.st_size)
        modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
    }
}

struct Cached<Value> {
    let stamp: FileStamp
    let value: Value?
}

extension Dictionary where Key == String {
    /// What was made from the file at `path` last time, or `make()` if the file changed.
    mutating func value<Made>(for path: String, _ stamp: FileStamp, make: () -> Made?) -> Made? where Value == Cached<Made> {
        if let cached = self[path], cached.stamp == stamp { return cached.value }
        let made = make()
        self[path] = Cached(stamp: stamp, value: made)
        return made
    }
}
