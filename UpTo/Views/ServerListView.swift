import SwiftUI

struct ServerListView: View {
    var monitor: ServerMonitor

    private var showsSeconds: Bool {
        monitor.servers.contains { -$0.startTime.timeIntervalSinceNow < 60 }
    }

    var body: some View {
        if monitor.servers.isEmpty {
            EmptyStateView(title: "No servers running", subtitle: "Start a dev server to see it here")
        } else {
            // One timeline drives the uptime of every row. Only the first minute counts seconds.
            TimelineView(.periodic(from: .now, by: showsSeconds ? 1 : 20)) { timeline in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(monitor.servers.enumerated()), id: \.element.id) { index, server in
                            ServerRowView(
                                server: server,
                                onOpen: { monitor.openInBrowser(server: server) },
                                onKill: {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        monitor.kill(server: server)
                                    }
                                },
                                staggerIndex: index,
                                now: timeline.date
                            )
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity
                            ))
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: monitor.servers.count)
                }
                .frame(maxHeight: 380)
            }
        }
    }
}
