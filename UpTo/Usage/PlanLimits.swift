import Foundation

/// How much of the user's plan is used, for the agents that don't write it next to their
/// sessions. Their own commands know: they ask their service, with the login the agent has.
/// Neither command starts a conversation or uses up anything.
///
/// Grok Build has `grok usage --json`, but it only answers for some accounts.
struct PlanLimits: Sendable {
    let home: String

    static let agents: [AgentKind] = [.claudeCode, .antigravity]

    /// What the agent remembers from the last time it was asked. Costs nothing.
    func remembered(by agent: AgentKind) -> LimitReport? {
        guard agent == .claudeCode, let state = FileManager.default.contents(atPath: home + "/.claude.json") else { return nil }
        return Self.claudeCode(state: state)
    }

    /// Runs the agent's command, which can take some seconds.
    func ask(_ agent: AgentKind) async -> LimitReport? {
        switch agent {
        case .claudeCode:
            // Prints text for people, but leaves the figures behind in its state file.
            _ = await AgentCommand(home: home).output(
                of: "claude", ["--safe-mode", "--no-session-persistence", "-p", "/usage"], adding: ["DISABLE_AUTOUPDATER": "1"]
            )
            return remembered(by: .claudeCode)
        case .antigravity:
            let answer = await AgentCommand(home: home).output(of: "agy", ["usage", "--json"])
            return answer.flatMap { Self.antigravity(answer: $0, at: Date()) }
        default:
            return nil
        }
    }

    static func claudeCode(state: Data) -> LimitReport? {
        struct State: Decodable { let cachedUsageUtilization: Usage? }
        struct Usage: Decodable { let fetchedAtMs: Double; let utilization: Utilization }
        struct Utilization: Decodable { let five_hour: Window?; let seven_day: Window?; let limits: [Limit]? }
        struct Window: Decodable { let utilization: Double?; let utilization_precise: Double?; let resets_at: String? }
        /// Some models have a weekly limit of their own.
        struct Limit: Decodable {
            struct Scope: Decodable { let model: Model? }
            struct Model: Decodable { let display_name: String? }
            let kind: String; let percent: Double?; let percent_precise: Double?; let resets_at: String?; let scope: Scope?
        }
        guard let usage = (try? JSONDecoder().decode(State.self, from: state))?.cachedUsageUtilization else { return nil }

        func limit(_ percent: Double?, _ minutes: Int, _ resetsAt: String?, scope: String? = nil) -> UsageLimit? {
            percent.map { UsageLimit(used: $0 / 100, minutes: minutes, resetsAt: resetsAt.flatMap(date), scope: scope) }
        }
        let windows = [(usage.utilization.five_hour, 300), (usage.utilization.seven_day, 10_080)].compactMap { window, minutes in
            window.flatMap { limit($0.utilization_precise ?? $0.utilization, minutes, $0.resets_at) }
        }
        let models = (usage.utilization.limits ?? []).filter { $0.kind == "weekly_scoped" }.compactMap { model in
            model.scope?.model?.display_name.flatMap {
                limit(model.percent_precise ?? model.percent, 10_080, model.resets_at, scope: $0)
            }
        }
        return LimitReport(agent: .claudeCode, timestamp: Int64(usage.fetchedAtMs / 1000), limits: windows + models)
    }

    static func antigravity(answer: Data, at time: Date) -> LimitReport? {
        struct Answer: Decodable { let command: Command }
        struct Command: Decodable { let data: Groups }
        struct Groups: Decodable { let groups: [Group] }
        struct Group: Decodable { let name: String; let buckets: [Bucket]? }
        struct Bucket: Decodable { let window: String?; let remaining_fraction: Double?; let reset_time: String? }
        guard let groups = (try? JSONDecoder().decode(Answer.self, from: answer))?.command.data.groups else { return nil }

        return LimitReport(agent: .antigravity, timestamp: Int64(time.timeIntervalSince1970), limits: groups.flatMap { group in
            (group.buckets ?? []).compactMap { bucket in
                guard let left = bucket.remaining_fraction, let minutes = ["5h": 300, "weekly": 10_080][bucket.window ?? ""]
                else { return nil }
                return UsageLimit(
                    used: 1 - left, minutes: minutes, resetsAt: bucket.reset_time.flatMap(date),
                    scope: group.name.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
                )
            }
            .sorted { $0.minutes < $1.minutes }
        })
    }

    private static func date(_ text: String) -> Date? {
        Timestamp.seconds(text).map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}

/// Runs an agent's own command line tool.
struct AgentCommand: Sendable {
    let home: String

    /// Where they run, so none of them takes a project of the user's for its own. A session
    /// in this folder is one of ours.
    static func folder(home: String) -> String { home + "/.upto/cache" }

    /// Apps don't get the search path of the user's shell. These are the places the agents'
    /// installers use.
    private var searchPath: [String] {
        [".local/bin", ".claude/local", ".bun/bin", ".npm-global/bin"].map { home + "/" + $0 }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }

    func find(_ name: String) -> String? {
        searchPath.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// What it printed, or nil if there is no such command, it failed, or it took too long.
    func output(
        of name: String, _ arguments: [String], adding variables: [String: String] = [:], timeout: TimeInterval = 60
    ) async -> Data? {
        guard let path = find(name) else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: Self.folder(home: home))
        process.environment = ProcessInfo.processInfo.environment
            .merging(["PATH": searchPath.joined(separator: ":")]) { $1 }
            .merging(variables) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .utility

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                let overdue = DispatchWorkItem { process.terminate() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: overdue)
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                overdue.cancel()
                continuation.resume(returning: process.terminationStatus == 0 ? output : nil)
            }
        }
    }
}
