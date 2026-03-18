import Foundation

struct DailyTokens: Identifiable {
    var id: String { date }
    let date: String           // "2026-01-07"
    let inputTokens: Int64
    let outputTokens: Int64

    var total: Int64 { inputTokens + outputTokens }
}

struct AgentUsage: Identifiable {
    let id: String
    let agentName: String
    let agentIcon: String
    let totalTokens: Int64
    let inputTokens: Int64
    let outputTokens: Int64
    let dailyTokens: [DailyTokens]  // sorted by date
    let sessionCount: Int?
    let lastUpdated: Date?

    var hasDailyData: Bool {
        !dailyTokens.isEmpty
    }

    func tokens(in range: UsageRange) -> Int64 {
        guard hasDailyData else { return totalTokens }
        switch range {
        case .all:
            return totalTokens
        case .days:
            return daily(in: range).reduce(0) { $0 + $1.total }
        }
    }

    func inputTokens(in range: UsageRange) -> Int64 {
        guard hasDailyData else { return inputTokens }
        switch range {
        case .all:
            return inputTokens
        case .days:
            return daily(in: range).reduce(0) { $0 + $1.inputTokens }
        }
    }

    func outputTokens(in range: UsageRange) -> Int64 {
        guard hasDailyData else { return outputTokens }
        switch range {
        case .all:
            return outputTokens
        case .days:
            return daily(in: range).reduce(0) { $0 + $1.outputTokens }
        }
    }

    func daily(in range: UsageRange) -> [DailyTokens] {
        switch range {
        case .all:
            return dailyTokens
        case .days(let n):
            let cutoffStr = cutoffDate(daysBack: n - 1)
            return dailyTokens.filter { $0.date >= cutoffStr }
        }
    }

    private func cutoffDate(daysBack: Int) -> String {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -daysBack, to: calendar.startOfDay(for: Date()))!
        return Self.dateFormatter.string(from: cutoff)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

enum UsageRange: Hashable {
    case days(Int)
    case all

    var label: String {
        switch self {
        case .days(1): return "Today"
        case .days(let n): return "\(n)d"
        case .all: return "All"
        }
    }

    static let options: [UsageRange] = [.days(1), .days(3), .days(7), .days(15), .days(30)]
}
