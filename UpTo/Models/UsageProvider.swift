import Foundation

protocol UsageProvider: AnyObject {
    var agentName: String { get }
    var agentIcon: String { get }
    func fetchQuickUsage() -> AgentUsage?
    func fetchUsage(recentDays: Int?) async -> AgentUsage?
}
