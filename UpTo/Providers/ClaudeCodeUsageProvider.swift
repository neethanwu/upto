import Foundation

/// Parses Claude Code session JSONL files for token usage data.
/// Uses fast string scanning (no JSON parsing) with file-level caching.
/// Thread-safe via NSLock.
final class ClaudeCodeUsageProvider: UsageProvider {
    let agentName = "Claude Code"
    let agentIcon = "terminal"

    private let claudeDir: String = {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude"
    }()

    private var fileCache: [String: (Date, [(String, Int64, Int64)])] = [:]
    private let cacheLock = NSLock()
    private let tzOffsetSeconds: Int = TimeZone.current.secondsFromGMT()

    func fetchQuickUsage() -> AgentUsage? { nil }

    /// Parse session files modified within the last `recentDays`.
    /// If recentDays is nil, parses all files.
    func fetchUsage(recentDays: Int?) async -> AgentUsage? {
        let dailyData = parseSessions(recentDays: recentDays)

        guard !dailyData.isEmpty else { return nil }

        let totalInput = dailyData.reduce(0) { $0 + $1.inputTokens }
        let totalOutput = dailyData.reduce(0) { $0 + $1.outputTokens }
        let sessionCount = readSessionCount()

        return AgentUsage(
            id: "claude-code",
            agentName: agentName,
            agentIcon: agentIcon,
            totalTokens: totalInput + totalOutput,
            inputTokens: totalInput,
            outputTokens: totalOutput,
            dailyTokens: dailyData,
            sessionCount: sessionCount,
            lastUpdated: Date()
        )
    }

    // MARK: - Session Parsing

    private func parseSessions(recentDays: Int?) -> [DailyTokens] {
        let projectsDir = claudeDir + "/projects"
        let fm = FileManager.default

        guard let projectDirs = try? fm.contentsOfDirectory(atPath: projectsDir) else {
            return []
        }

        let modCutoff: Date?
        if let days = recentDays {
            modCutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())
        } else {
            modCutoff = nil
        }

        // Collect eligible files
        var allFiles: [(path: String, modDate: Date)] = []
        for project in projectDirs {
            let projectPath = projectsDir + "/" + project
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: projectPath, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard let files = try? fm.contentsOfDirectory(atPath: projectPath) else {
                continue
            }
            for file in files {
                guard file.hasSuffix(".jsonl"), !file.contains("subagent") else { continue }
                let filePath = projectPath + "/" + file
                if let attrs = try? fm.attributesOfItem(atPath: filePath),
                   let modDate = attrs[.modificationDate] as? Date {
                    if let cutoff = modCutoff, modDate < cutoff { continue }
                    allFiles.append((filePath, modDate))
                }
            }
        }

        // Parse only new/modified files
        var newEntries: [(String, Date, [(String, Int64, Int64)])] = []

        cacheLock.lock()
        let currentCache = fileCache
        cacheLock.unlock()

        for (path, modDate) in allFiles {
            if let cached = currentCache[path], cached.0 >= modDate {
                continue
            }
            let entries = parseSessionFileFast(path)
            newEntries.append((path, modDate, entries))
        }

        // Update cache
        cacheLock.lock()
        for (path, modDate, entries) in newEntries {
            fileCache[path] = (modDate, entries)
        }
        let eligiblePaths = Set(allFiles.map(\.path))
        let snapshot = fileCache.filter { eligiblePaths.contains($0.key) }
        cacheLock.unlock()

        // Aggregate
        var dailyInput: [String: Int64] = [:]
        var dailyOutput: [String: Int64] = [:]
        for (_, (_, entries)) in snapshot {
            for (date, input, output) in entries {
                dailyInput[date, default: 0] += input
                dailyOutput[date, default: 0] += output
            }
        }

        let allDates = Set(dailyInput.keys).union(dailyOutput.keys).sorted()
        return allDates.map { date in
            DailyTokens(
                date: date,
                inputTokens: dailyInput[date] ?? 0,
                outputTokens: dailyOutput[date] ?? 0
            )
        }
    }

    // MARK: - Fast String Scanning

    private func parseSessionFileFast(_ path: String) -> [(String, Int64, Int64)] {
        guard let data = FileManager.default.contents(atPath: path),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }

        var results: [(String, Int64, Int64)] = []

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains("\"type\":\"assistant\"") || line.contains("\"type\": \"assistant\"") else {
                continue
            }

            guard let date = extractLocalDate(from: line) else { continue }

            let input = extractNumber(from: line, key: "\"input_tokens\":")
                ?? extractNumber(from: line, key: "\"input_tokens\": ")
                ?? 0
            let output = extractNumber(from: line, key: "\"output_tokens\":")
                ?? extractNumber(from: line, key: "\"output_tokens\": ")
                ?? 0

            results.append((date, input, output))
        }

        return results
    }

    private func extractNumber(from line: Substring, key: String) -> Int64? {
        guard let range = line.range(of: key) else { return nil }
        var idx = range.upperBound
        while idx < line.endIndex && line[idx] == " " { idx = line.index(after: idx) }
        var num: Int64 = 0
        var found = false
        while idx < line.endIndex && line[idx].isNumber {
            num = num * 10 + Int64(line[idx].asciiValue! - 48)
            idx = line.index(after: idx)
            found = true
        }
        return found ? num : nil
    }

    private func extractLocalDate(from line: Substring) -> String? {
        guard let start = line.range(of: "\"timestamp\":\"")?.upperBound
                ?? line.range(of: "\"timestamp\": \"")?.upperBound else {
            return nil
        }
        guard let dateEnd = line.index(start, offsetBy: 13, limitedBy: line.endIndex) else {
            return nil
        }

        let stamp = line[start..<dateEnd]
        guard stamp.count == 13,
              stamp[stamp.index(stamp.startIndex, offsetBy: 10)] == "T" else {
            return nil
        }

        let yearStr = stamp[stamp.startIndex..<stamp.index(stamp.startIndex, offsetBy: 4)]
        let monthStr = stamp[stamp.index(stamp.startIndex, offsetBy: 5)..<stamp.index(stamp.startIndex, offsetBy: 7)]
        let dayStr = stamp[stamp.index(stamp.startIndex, offsetBy: 8)..<stamp.index(stamp.startIndex, offsetBy: 10)]
        let hourStr = stamp[stamp.index(stamp.startIndex, offsetBy: 11)..<stamp.index(stamp.startIndex, offsetBy: 13)]

        guard var year = Int(yearStr), var month = Int(monthStr),
              var day = Int(dayStr), let hour = Int(hourStr) else {
            return nil
        }

        let localHour = hour + tzOffsetSeconds / 3600
        if localHour < 0 {
            day -= 1
            if day < 1 { month -= 1; if month < 1 { month = 12; year -= 1 }; day = daysInMonth(month, year: year) }
        } else if localHour >= 24 {
            day += 1
            let maxDay = daysInMonth(month, year: year)
            if day > maxDay { day = 1; month += 1; if month > 12 { month = 1; year += 1 } }
        }

        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private func daysInMonth(_ month: Int, year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28
        default: return 30
        }
    }

    // MARK: - Metadata

    private func readSessionCount() -> Int? {
        let statsPath = claudeDir + "/stats-cache.json"
        guard let data = FileManager.default.contents(atPath: statsPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["totalSessions"] as? Int
    }
}
