import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class ServerMonitor {
    private(set) var servers: [DevServer] = []

    @ObservationIgnored private var poller: Poller?

    init() {
        poller = Poller(visible: 2, hidden: 15) { [weak self] in await self?.scan() }
        poller?.refresh()
    }

    func setVisible(_ visible: Bool) { poller?.isVisible = visible }
    func refresh() { poller?.refresh() }

    func kill(server: DevServer) {
        ProcessTable.terminate(server.pid, startedAt: server.startTime)
        servers.removeAll { $0.id == server.id }
    }

    func openInBrowser(server: DevServer) {
        guard let url = URL(string: "http://localhost:\(server.port)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func scan() async {
        let found = await Task.detached(priority: .utility) {
            ProcessTable.listeners().map(DevServer.init)
        }.value
        if found != servers { servers = found }
    }
}
