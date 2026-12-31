import Foundation
import Observation

@MainActor
@Observable
final class UsageMonitor {
    private(set) var agents: [AgentUsage] = []
    /// How much of the unread history has been indexed. Only set while that takes noticeable time.
    private(set) var progress: Double?

    @ObservationIgnored private let indexer = UsageIndexer()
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
    func refresh() { poller?.refresh() }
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
        } catch {
            NSLog("upto: usage scan failed: \(error)")
        }
    }

    private func show(_ usage: [AgentUsage]) {
        if usage != agents { agents = usage }
    }
}
