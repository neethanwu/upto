import Foundation
import Observation

@MainActor
@Observable
final class UsageMonitor {
    private(set) var agents: [AgentUsage] = []
    /// How much of the unread history has been indexed. Only set while that takes noticeable time.
    private(set) var progress: Double?

    @ObservationIgnored private let indexer = UsageIndexer()
    @ObservationIgnored private let plans = PlanLimits(home: FileManager.default.homeDirectoryForCurrentUser.path)
    @ObservationIgnored private var limitsAsked = Date.distantPast
    @ObservationIgnored private var isAskingForLimits = false
    @ObservationIgnored private var poller: Poller?
    @ObservationIgnored private var isScanning = false

    init() {
        // Nothing outside the popover shows usage, so a closed popover only needs a rare scan
        // to keep the next one short.
        poller = Poller(visible: 5, hidden: 600) { [weak self] in await self?.scan() }
        Task {
            if let saved = try? await indexer.currentUsage() { show(saved) }
            poller?.refresh()
        }
    }

    func setVisible(_ visible: Bool) { poller?.isVisible = visible }

    /// The user asked for it.
    func refresh() {
        poller?.refresh()
        askForLimits(ifOlderThan: 60)
    }

    func claudeCompactionSize() async -> Int64? { await indexer.claudeCompactionSize() }

    private func scan() async {
        isScanning = true
        defer {
            isScanning = false
            progress = nil
        }
        do {
            let usage = try await indexer.scan { fraction, partial in
                Task { @MainActor [weak self] in
                    guard let self, self.isScanning else { return } // arrived after the scan ended
                    self.progress = fraction
                    if let partial { self.show(partial) }
                }
            }
            show(usage)
            if poller?.isVisible == true { askForLimits(ifOlderThan: 900) }
        } catch {
            NSLog("upto: usage scan failed: \(error)")
        }
    }

    /// Only ever happens while someone is looking, as it starts a program for each agent.
    private func askForLimits(ifOlderThan age: TimeInterval) {
        guard !isAskingForLimits, -limitsAsked.timeIntervalSinceNow > age else { return }
        let asked = PlanLimits.agents.filter { agent in agents.contains { $0.agent == agent } }
        guard !asked.isEmpty else { return }
        isAskingForLimits = true
        limitsAsked = Date()
        Task {
            await withTaskGroup(of: Void.self) { group in
                for agent in asked {
                    group.addTask { [plans] in
                        let remembered = plans.remembered(by: agent)
                        await self.add(remembered)
                        // It may have been asked a moment ago, by the user.
                        if let remembered, Date().timeIntervalSince1970 - Double(remembered.timestamp) < age { return }
                        await self.add(await plans.ask(agent))
                    }
                }
            }
            isAskingForLimits = false
        }
    }

    private func add(_ report: LimitReport?) async {
        if let report, let usage = try? await indexer.add(report) { show(usage) }
    }

    private func show(_ usage: [AgentUsage]) {
        if usage != agents { agents = usage }
    }
}
