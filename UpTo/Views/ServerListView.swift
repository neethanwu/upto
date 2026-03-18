import SwiftUI

struct ServerListView: View {
    var monitor: ServerMonitor

    var body: some View {
        if monitor.servers.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(monitor.servers) { server in
                        ServerRowView(
                            server: server,
                            onOpen: { monitor.openInBrowser(server: server) },
                            onKill: {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    monitor.kill(server: server)
                                }
                            }
                        )
                    }
                }
            }
            .frame(maxHeight: 380)
        }
    }

    private var emptyState: EmptyStateView {
        EmptyStateView(title: "No servers running", subtitle: "Start a dev server to see it here")
    }
}
