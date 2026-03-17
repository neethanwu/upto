import Foundation

struct AgentUsage: Identifiable {
    let id: String
    let agentName: String
    let agentIcon: String          // SF Symbol name
    let totalTokens: Int64
    let inputOutput: Int64         // input + output tokens
    let readWrite: Int64           // cache read + cache creation tokens
    let sessionCount: Int?
    let lastUpdated: Date?
}
