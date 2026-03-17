import Foundation

protocol UsageProvider {
    var agentName: String { get }
    var agentIcon: String { get }
    func fetchUsage() async -> AgentUsage?
}
