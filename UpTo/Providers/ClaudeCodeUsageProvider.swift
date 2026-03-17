import Foundation

struct ClaudeCodeUsageProvider: UsageProvider {
    let agentName = "Claude Code"
    let agentIcon = "terminal"

    private let statsPath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.claude/stats-cache.json"
    }()

    func fetchUsage() async -> AgentUsage? {
        guard let data = FileManager.default.contents(atPath: statsPath) else {
            return nil
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        guard let modelUsage = json["modelUsage"] as? [String: [String: Any]] else {
            return nil
        }

        var totalInput: Int64 = 0
        var totalOutput: Int64 = 0
        var totalCacheRead: Int64 = 0
        var totalCacheCreation: Int64 = 0

        for (_, usage) in modelUsage {
            totalInput += int64(usage["inputTokens"])
            totalOutput += int64(usage["outputTokens"])
            totalCacheRead += int64(usage["cacheReadInputTokens"])
            totalCacheCreation += int64(usage["cacheCreationInputTokens"])
        }

        let inputOutput = totalInput + totalOutput
        let readWrite = totalCacheRead + totalCacheCreation

        let sessionCount = json["totalSessions"] as? Int
        let lastUpdated = parseDate(json["lastComputedDate"] as? String)

        return AgentUsage(
            id: "claude-code",
            agentName: agentName,
            agentIcon: agentIcon,
            totalTokens: inputOutput + readWrite,
            inputOutput: inputOutput,
            readWrite: readWrite,
            sessionCount: sessionCount,
            lastUpdated: lastUpdated
        )
    }

    private func int64(_ value: Any?) -> Int64 {
        if let n = value as? Int64 { return n }
        if let n = value as? Int { return Int64(n) }
        if let n = value as? Double { return Int64(n) }
        return 0
    }

    private func parseDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: string)
    }
}
