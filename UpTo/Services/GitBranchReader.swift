import Foundation

enum GitBranchReader {
    /// The branch checked out at `path`, or in the closest folder above it that is a git
    /// checkout. Reads the files directly, so it is cheap enough to repeat.
    static func branch(at path: String) -> String? {
        var folder = URL(fileURLWithPath: path)
        while folder.path != "/" {
            if let branch = head(ofGitEntry: folder.appendingPathComponent(".git")) { return branch }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    private static func head(ofGitEntry entry: URL) -> String? {
        var gitFolder = entry
        // In a worktree, `.git` is a file pointing at the real folder.
        if let pointer = try? String(contentsOf: entry, encoding: .utf8), pointer.hasPrefix("gitdir: ") {
            let target = pointer.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            gitFolder = URL(fileURLWithPath: target, relativeTo: entry.deletingLastPathComponent())
        }
        guard let head = try? String(contentsOf: gitFolder.appendingPathComponent("HEAD"), encoding: .utf8) else {
            return nil
        }
        let reference = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if reference.hasPrefix("ref: refs/heads/") { return String(reference.dropFirst("ref: refs/heads/".count)) }
        return reference.count >= 7 ? String(reference.prefix(7)) : nil // detached: a commit hash
    }
}
