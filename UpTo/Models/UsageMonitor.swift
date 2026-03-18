import Combine
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class UsageMonitor {
    var agents: [AgentUsage] = []
    var isLoading = true
    var parseProgress: Double = 0  // 0.0 to 1.0, 1.0 = done

    private var timer: AnyCancellable?
    private let pollInterval: TimeInterval = 30
    private let providers: [ClaudeCodeUsageProvider] = [
        ClaudeCodeUsageProvider()
    ]

    init() {
        loadFromCache()

        Task.detached { [weak self] in
            guard let self else { return }
            for provider in self.providers {
                provider.fetchProgressively(batchSize: 5) { usage, progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if let idx = self.agents.firstIndex(where: { $0.id == usage.id }) {
                            self.agents[idx] = usage
                        } else {
                            self.agents.append(usage)
                        }
                        withAnimation(.easeOut(duration: 0.2)) {
                            self.parseProgress = progress
                        }
                        if self.isLoading {
                            withAnimation(.easeOut(duration: 0.3)) {
                                self.isLoading = false
                            }
                        }
                    }
                }
            }
            Task { @MainActor [weak self] in
                withAnimation(.easeOut(duration: 0.3)) {
                    self?.parseProgress = 1.0
                }
            }
        }

        startPolling()
    }

    private func loadFromCache() {
        var results: [AgentUsage] = []
        for provider in providers {
            if let usage = provider.fetchQuickUsage() {
                results.append(usage)
                isLoading = false
                parseProgress = 1.0 // Cache is complete data
            } else {
                results.append(AgentUsage(
                    id: provider.agentName.lowercased().replacingOccurrences(of: " ", with: "-"),
                    agentName: provider.agentName,
                    agentIcon: provider.agentIcon,
                    totalTokens: 0, inputTokens: 0, outputTokens: 0,
                    dailyTokens: [], sessionCount: nil, lastUpdated: nil
                ))
            }
        }
        agents = results
    }

    private func startPolling() {
        timer = Timer.publish(every: pollInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.refresh()
                }
            }
    }

    func refresh() async {
        for provider in providers {
            if let usage = await provider.fetchUsage(recentDays: 30) {
                if let idx = agents.firstIndex(where: { $0.id == usage.id }) {
                    agents[idx] = usage
                }
            }
        }
    }
}
