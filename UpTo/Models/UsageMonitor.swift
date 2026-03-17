import Combine
import Foundation
import Observation

@MainActor
@Observable
final class UsageMonitor {
    var agents: [AgentUsage] = []

    private var timer: AnyCancellable?
    private let pollInterval: TimeInterval = 30
    private let providers: [UsageProvider] = [
        ClaudeCodeUsageProvider()
    ]

    init() {
        startPolling()
    }

    private func startPolling() {
        Task { await fetchAll() }

        timer = Timer.publish(every: pollInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.fetchAll()
                }
            }
    }

    func refresh() async {
        await fetchAll()
    }

    private func fetchAll() async {
        var results: [AgentUsage] = []
        for provider in providers {
            if let usage = await provider.fetchUsage() {
                results.append(usage)
            }
        }
        agents = results
    }
}
