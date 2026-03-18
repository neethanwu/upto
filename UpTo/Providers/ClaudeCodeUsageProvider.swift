import Foundation

/// Parses Claude Code session JSONL files for token usage data.
/// Uses persistent disk cache + progressive newest-first parsing.
final class ClaudeCodeUsageProvider: UsageProvider {
    let agentName = "Claude Code"
    let agentIcon = "terminal"

    private let claudeDir: String = {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude"
    }()

    private let cachePath: String = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.path + "/.upto/cache"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir + "/claude-code.json"
    }()

    private var fileCache: [String: (TimeInterval, [(String, Int64, Int64)])] = [:]
    private let cacheLock = NSLock()
    private let tzOffsetSeconds: Int = TimeZone.current.secondsFromGMT()
    private var diskCacheLoaded = false

    // MARK: - Public API

    /// Instant load from disk cache. Returns nil if no cache exists.
    func fetchQuickUsage() -> AgentUsage? {
        if !diskCacheLoaded {
            loadDiskCache()
            diskCacheLoaded = true
        }

        cacheLock.lock()
        let snapshot = fileCache
        cacheLock.unlock()

        guard !snapshot.isEmpty else { return nil }
        return aggregateToUsage(from: snapshot)
    }

    /// Full incremental parse. Only re-parses changed files.
    func fetchUsage(recentDays: Int?) async -> AgentUsage? {
        if !diskCacheLoaded {
            loadDiskCache()
            diskCacheLoaded = true
        }

        parseSessions()
        saveDiskCache()

        cacheLock.lock()
        let snapshot = fileCache
        cacheLock.unlock()

        guard !snapshot.isEmpty else { return nil }
        return aggregateToUsage(from: snapshot)
    }

    /// Progressive parse: parses newest files first, calls onProgress after each batch.
    /// Progress is (AgentUsage, fractionComplete 0.0-1.0).
    func fetchProgressively(batchSize: Int = 5, onProgress: @escaping (AgentUsage, Double) -> Void) {
        if !diskCacheLoaded {
            loadDiskCache()
            diskCacheLoaded = true
        }

        let filesToParse = collectChangedFiles()

        guard !filesToParse.isEmpty else {
            cacheLock.lock()
            let snapshot = fileCache
            cacheLock.unlock()
            if !snapshot.isEmpty {
                onProgress(aggregateToUsage(from: snapshot), 1.0)
            }
            return
        }

        let sorted = filesToParse.sorted { $0.modTime > $1.modTime }
        let total = sorted.count

        for batchStart in stride(from: 0, to: total, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, total)
            let batch = sorted[batchStart..<batchEnd]

            for file in batch {
                let entries = parseSessionFileFast(file.path)
                cacheLock.lock()
                fileCache[file.path] = (file.modTime, entries)
                cacheLock.unlock()
            }

            let fraction = Double(batchEnd) / Double(total)

            cacheLock.lock()
            let snapshot = fileCache
            cacheLock.unlock()
            onProgress(aggregateToUsage(from: snapshot), fraction)
        }

        saveDiskCache()
    }

    // MARK: - File Collection

    private struct FileInfo {
        let path: String
        let modTime: TimeInterval
    }

    private func collectChangedFiles() -> [FileInfo] {
        let projectsDir = claudeDir + "/projects"
        let fm = FileManager.default

        guard let projectDirs = try? fm.contentsOfDirectory(atPath: projectsDir) else {
            return []
        }

        cacheLock.lock()
        let currentCache = fileCache
        cacheLock.unlock()

        var changed: [FileInfo] = []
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
                    let modTime = modDate.timeIntervalSince1970
                    if let cached = currentCache[filePath], cached.0 >= modTime {
                        continue // Already cached and not modified
                    }
                    changed.append(FileInfo(path: filePath, modTime: modTime))
                }
            }
        }

        return changed
    }

    // MARK: - Non-progressive parse (for poll refresh)

    private func parseSessions() {
        let changed = collectChangedFiles()

        for file in changed {
            let entries = parseSessionFileFast(file.path)
            cacheLock.lock()
            fileCache[file.path] = (file.modTime, entries)
            cacheLock.unlock()
        }
    }

    // MARK: - Aggregation

    private func aggregateToUsage(from cache: [String: (TimeInterval, [(String, Int64, Int64)])]) -> AgentUsage {
        var dailyInput: [String: Int64] = [:]
        var dailyOutput: [String: Int64] = [:]
        for (_, (_, entries)) in cache {
            for (date, input, output) in entries {
                dailyInput[date, default: 0] += input
                dailyOutput[date, default: 0] += output
            }
        }

        let allDates = Set(dailyInput.keys).union(dailyOutput.keys).sorted()
        let dailyTokens = allDates.map { date in
            DailyTokens(
                date: date,
                inputTokens: dailyInput[date] ?? 0,
                outputTokens: dailyOutput[date] ?? 0
            )
        }

        let totalInput = dailyTokens.reduce(0) { $0 + $1.inputTokens }
        let totalOutput = dailyTokens.reduce(0) { $0 + $1.outputTokens }

        return AgentUsage(
            id: "claude-code",
            agentName: agentName,
            agentIcon: agentIcon,
            totalTokens: totalInput + totalOutput,
            inputTokens: totalInput,
            outputTokens: totalOutput,
            dailyTokens: dailyTokens,
            sessionCount: readSessionCount(),
            lastUpdated: Date()
        )
    }

    // MARK: - Disk Cache

    private func loadDiskCache() {
        guard let data = FileManager.default.contents(atPath: cachePath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["version"] as? Int, version == 1,
              let files = json["files"] as? [String: [String: Any]] else {
            return
        }

        cacheLock.lock()
        for (path, info) in files {
            guard let modDate = info["modDate"] as? TimeInterval,
                  let entries = info["entries"] as? [[Any]] else {
                continue
            }
            var parsed: [(String, Int64, Int64)] = []
            for entry in entries {
                guard entry.count == 3,
                      let date = entry[0] as? String,
                      let input = (entry[1] as? NSNumber)?.int64Value,
                      let output = (entry[2] as? NSNumber)?.int64Value else {
                    continue
                }
                parsed.append((date, input, output))
            }
            fileCache[path] = (modDate, parsed)
        }
        cacheLock.unlock()
    }

    private func saveDiskCache() {
        cacheLock.lock()
        let snapshot = fileCache
        cacheLock.unlock()

        var files: [String: Any] = [:]
        for (path, (modDate, entries)) in snapshot {
            files[path] = [
                "modDate": modDate,
                "entries": entries.map { [$0.0, $0.1, $0.2] as [Any] }
            ] as [String: Any]
        }

        let json: [String: Any] = ["version": 1, "files": files]
        if let data = try? JSONSerialization.data(withJSONObject: json) {
            FileManager.default.createFile(atPath: cachePath, contents: data)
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
                ?? extractNumber(from: line, key: "\"input_tokens\": ") ?? 0
            let output = extractNumber(from: line, key: "\"output_tokens\":")
                ?? extractNumber(from: line, key: "\"output_tokens\": ") ?? 0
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
                ?? line.range(of: "\"timestamp\": \"")?.upperBound else { return nil }
        guard let dateEnd = line.index(start, offsetBy: 13, limitedBy: line.endIndex) else { return nil }
        let stamp = line[start..<dateEnd]
        guard stamp.count == 13, stamp[stamp.index(stamp.startIndex, offsetBy: 10)] == "T" else { return nil }

        let yearStr = stamp[stamp.startIndex..<stamp.index(stamp.startIndex, offsetBy: 4)]
        let monthStr = stamp[stamp.index(stamp.startIndex, offsetBy: 5)..<stamp.index(stamp.startIndex, offsetBy: 7)]
        let dayStr = stamp[stamp.index(stamp.startIndex, offsetBy: 8)..<stamp.index(stamp.startIndex, offsetBy: 10)]
        let hourStr = stamp[stamp.index(stamp.startIndex, offsetBy: 11)..<stamp.index(stamp.startIndex, offsetBy: 13)]

        guard var year = Int(yearStr), var month = Int(monthStr),
              var day = Int(dayStr), let hour = Int(hourStr) else { return nil }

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

    private func readSessionCount() -> Int? {
        let statsPath = claudeDir + "/stats-cache.json"
        guard let data = FileManager.default.contents(atPath: statsPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["totalSessions"] as? Int
    }
}
