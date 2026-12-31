import AppKit

/// Brings the window a session runs in to the front.
enum SessionWindow {
    /// Terminals that run their shells in a separate server aren't among a session's parents,
    /// so these tell which app it belongs to. The only variables that are ever looked at.
    static let variables: Set<String> = [hostApp, rexBlock]
    /// Set by macOS for everything an app starts, and handed on from there.
    private static let hostApp = "__CFBundleIdentifier"
    /// The pane, in the Rex terminal.
    private static let rexBlock = "REX_BLOCK"

    /// Returns false if there is no such window, as for a session in a detached tmux.
    @MainActor
    static func show(pid: Int32) async -> Bool {
        let environment = ProcessTable.launch(of: pid, variables: variables)?.environment ?? [:]
        let parents = ProcessTable.withParents(pid)

        if let app = parents.lazy.compactMap({ NSRunningApplication(processIdentifier: $0) })
            .first(where: { $0.activationPolicy == .regular }) {
            return await activate(app)
        }
        if let block = environment[rexBlock],
           let server = parents.lazy.compactMap(ProcessTable.path).first(where: { $0.hasSuffix("/rex") }) {
            await RexTerminal(command: server).select(block: block)
            return await activate(running("com.superlogical.rex"))
        }
        return await activate(environment[hostApp].flatMap(running))
    }

    @MainActor
    private static func running(_ bundleIdentifier: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { $0.activationPolicy == .regular }
    }

    /// Opens the running app again, as a click in the Dock does. Since macOS 14 a request to
    /// `activate()` it can be ignored when it comes from an app that isn't active itself.
    @MainActor
    private static func activate(_ app: NSRunningApplication?) async -> Bool {
        guard let app, let url = app.bundleURL else { return false }
        return await (try? NSWorkspace.shared.openApplication(at: url, configuration: .init())) != nil
    }
}

/// The Rex terminal keeps its panes in a server, whose program also takes commands. What the
/// app shows is up to the app, which is asked by AppleScript. macOS wants the user's consent
/// for that the first time.
struct RexTerminal: Sendable {
    let command: String

    /// The app's sessions have tabs, which Rex calls windows, and those have panes, its blocks.
    struct Session: Decodable {
        struct Tab: Decodable { let window_id: String; let layers: [Layer] }
        struct Layer: Decodable { let blocks: [Block] }
        struct Block: Decodable { let block_id: String }
        let session_id: String
        /// The tab that the app shows, or will when it gets to this session.
        let active_window_id: String?
        let windows: [Tab]

        /// How many tabs further the pane is than the one on screen. Nil if it isn't in this session.
        func steps(to block: String) -> Int? {
            guard let wanted = windows.firstIndex(where: { $0.layers.contains { $0.blocks.contains { $0.block_id == block } } })
            else { return nil }
            return wanted - (windows.firstIndex { $0.window_id == active_window_id } ?? wanted)
        }
    }

    /// Shows the pane in the app.
    func select(block: String) async {
        await Task.detached(priority: .userInitiated) {
            guard let session = session(of: block) else { return }
            // Scripts can only ask for the next tab or the one before. Looks again afterwards, in
            // case the app was on another tab than the server thought.
            var steps = session.steps(to: block) ?? 0
            for _ in 0..<3 {
                _ = Self.run("/usr/bin/osascript", ["-e", Self.showScript, session.session_id, String(steps)])
                steps = inspect(session.session_id)?.steps(to: block) ?? 0
                if steps == 0 { break }
            }
            _ = rex(["focus", block, "--session", session.session_id])
        }.value
    }

    /// Rex only looks in one session at a time, and a pane doesn't know which one it is in.
    func session(of block: String) -> Session? {
        struct List: Decodable { struct Item: Decodable { let session_id: String }; let sessions: [Item] }
        let list = try? JSONDecoder().decode(List.self, from: rex(["ls", "--json"]))
        return list?.sessions.lazy.compactMap { inspect($0.session_id) }.first { $0.steps(to: block) != nil }
    }

    private func inspect(_ session: String) -> Session? {
        try? JSONDecoder().decode(Session.self, from: rex(["session", "inspect", session, "--json"]))
    }

    /// Takes the session as an argument, so nothing is ever pasted into the script.
    private static let showScript = """
        on run {wanted, steps}
            set steps to steps as integer
            tell application id "com.superlogical.rex"
                show (first session whose id ends with wanted)
                repeat steps times
                    perform "client.tab.next"
                end repeat
                repeat -steps times
                    perform "client.tab.previous"
                end repeat
            end tell
        end run
        """

    private func rex(_ arguments: [String]) -> Data {
        Self.run(command, ["--timeout", "2s", "--autostart=false"] + arguments)
    }

    private static func run(_ command: String, _ arguments: [String]) -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return Data() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }
}
