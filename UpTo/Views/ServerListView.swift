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
            let leftBehind = monitor.servers.filter(\.isLeftBehind)
            // One timeline drives the uptime of every row. Only the first minute counts seconds.
            TimelineView(.periodic(from: .now, by: showsSeconds ? 1 : 20)) { timeline in
                RowList {
                    rows(monitor.servers.filter { !$0.isLeftBehind }, now: timeline.date)
                    if !leftBehind.isEmpty {
                        LeftBehindHeader(
                            count: leftBehind.count,
                            isFirst: leftBehind.count == monitor.servers.count,
                            onStopAll: monitor.stopLeftBehind
                        )
                        rows(leftBehind, now: timeline.date)
                    }
                }
            }
        }
    }

    private func rows(_ servers: [DevServer], now: Date) -> some View {
        ForEach(servers) { server in
            ServerRowView(
                server: server,
                onOpen: { monitor.openInBrowser(server: server) },
                onStop: { monitor.stop(server) },
                now: now
            )
        }
    }
}

private struct LeftBehindHeader: View {
    let count: Int
    let isFirst: Bool
    let onStopAll: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            Text("Left running by agents that have quit")
                .font(.rowDetail)
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: onStopAll) {
                Text(count == 1 ? "Stop" : "Stop all")
                    .font(.action)
                    .foregroundStyle(isHovering ? Color.destructiveRed(colorScheme) : .primary)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .animation(Timing.hover, value: isHovering)
        }
        .padding(.horizontal, Spacing.rowH)
        .padding(.top, isFirst ? 6 : 18)
        .padding(.bottom, 4)
    }
}
