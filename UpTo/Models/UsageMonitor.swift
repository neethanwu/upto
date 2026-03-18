import Combine
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class UsageMonitor {
    var agents: [AgentUsage] = []
    var isLoading = true

    private var timer: AnyCancellable?
    private let pollInterval: TimeInterval = 30
    private let providers: [ClaudeCodeUsageProvider] = [
        ClaudeCodeUsageProvider()
    ]

    init() {
        // Show agent placeholders immediately (name + icon, no data yet)
        agents = providers.map { provider in
            AgentUsage(
                id: provider.agentName.lowercased().replacingOccurrences(of: " ", with: "-"),
                agentName: provider.agentName,
                agentIcon: provider.agentIcon,
                totalTokens: 0, inputTokens: 0, outputTokens: 0,
                dailyTokens: [], sessionCount: nil, lastUpdated: nil
            )
        }

        // Parse recent session files
        Task {
            await fetchRecent()
            withAnimation(.easeOut(duration: 0.3)) {
                isLoading = false
            }
        }

        startPolling()
    }

    private func startPolling() {
        timer = Timer.publish(every: pollInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.fetchRecent()
                }
            }
    }

    func refresh() async {
        await fetchRecent()
    }

    private func fetchRecent() async {
        var results: [AgentUsage] = []
        for provider in providers {
            if let usage = await provider.fetchUsage(recentDays: 30) {
                results.append(usage)
            }
        }
        if !results.isEmpty {
            agents = results
        }
    }
}
