import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AgentMonitor {
    /// Waiting for the user, longest first, then the rest of the ones at work.
    private(set) var active: [AgentSession] = []
    /// Everything else, most recently used first.
    private(set) var idle: [AgentSession] = []

    var waitingCount: Int { active.count { $0.state == .needsYou } }

    var alertsEnabled: Bool {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: Self.alertsKey) }
    }
    private static let alertsKey = "alertWhenAgentNeedsYou"

    @ObservationIgnored private let watcher = AgentWatcher()
    @ObservationIgnored private let compactionSize: () async -> Int64?
    @ObservationIgnored private var alerts = AgentAlerts()
    @ObservationIgnored private var poller: Poller?

    /// `compactionSize` tells how large a Claude Code conversation can get.
    init(compactionSize: @escaping () async -> Int64?) {
        self.compactionSize = compactionSize
        alertsEnabled = UserDefaults.standard.object(forKey: Self.alertsKey) as? Bool ?? true
        Notifier.shared.onClick = { [weak self] id in self?.show(id: id) }
        poller = Poller(visible: 2, hidden: 5) { [weak self] in await self?.scan() }
        poller?.refresh()
    }

    func setVisible(_ visible: Bool) { poller?.isVisible = visible }
    func refresh() { poller?.refresh() }

    private func scan() async {
        let isVisible = poller?.isVisible ?? false
        let sessions = await watcher.sessions(
            withContext: isVisible, claudeLimit: isVisible ? await compactionSize() : nil
        )
        let (active, idle) = Self.sorted(sessions)
        if active != self.active { self.active = active }
        if idle != self.idle { self.idle = idle }

        let (due, over) = alerts.update(sessions)
        Notifier.shared.withdraw(ids: over)
        guard alertsEnabled else { return }
        for session in due {
            Notifier.shared.post(
                id: session.id, title: "\(session.project) needs you",
                body: [session.agent.name, session.title].compactMap { $0 }.joined(separator: " · ")
            )
        }
    }

    static func sorted(_ sessions: [AgentSession]) -> (active: [AgentSession], idle: [AgentSession]) {
        func byAge(_ a: AgentSession, _ b: AgentSession) -> Bool {
            (a.since ?? .distantPast, a.id) < (b.since ?? .distantPast, b.id)
        }
        let waiting = sessions.filter { $0.state == .needsYou }.sorted(by: byAge)
        let working = sessions.filter { $0.state == .working }.sorted(by: byAge)
        let rest = sessions.filter { $0.state == .idle || $0.state == .unknown }.sorted { byAge($1, $0) }
        return (waiting + working, rest)
    }

    // MARK: - Bringing a session to the front

    private func show(id: String) {
        if let session = (active + idle).first(where: { $0.id == id }) { show(session) }
    }

    /// Activates the app the session runs in: the terminal, editor or desktop app that started
    /// it. Finds none if the session runs inside something like tmux.
    @discardableResult
    func show(_ session: AgentSession) -> Bool {
        var pid = session.pid
        for _ in 0..<20 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                return app.activate()
            }
            guard let parent = ProcessTable.facts(of: pid)?.parent else { break }
            pid = parent
        }
        return false
    }
}
