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
                ScrollView {
                    VStack(spacing: 0) {
                        rows(monitor.servers.filter { !$0.isLeftBehind }, now: timeline.date)
                        if !leftBehind.isEmpty {
                            LeftBehindHeader(
                                count: leftBehind.count,
                                hasDivider: leftBehind.count < monitor.servers.count,
                                onStopAll: { withAnimation(Timing.stateChange) { monitor.stopLeftBehind() } }
                            )
                            rows(leftBehind, now: timeline.date)
                        }
                    }
                    .animation(Timing.stateChange, value: monitor.servers.map(\.id))
                }
                .frame(maxHeight: Spacing.contentMaxHeight)
            }
        }
    }

    private func rows(_ servers: [DevServer], now: Date) -> some View {
        ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
            ServerRowView(
                server: server,
                onOpen: { monitor.openInBrowser(server: server) },
                onStop: { withAnimation(Timing.stateChange) { monitor.stop(server) } },
                staggerIndex: index,
                now: now
            )
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        }
    }
}

private struct LeftBehindHeader: View {
    let count: Int
    let hasDivider: Bool
    let onStopAll: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            if hasDivider { Divider().opacity(0.5).padding(.horizontal, Spacing.rowH).padding(.top, 2) }
            HStack {
                Text("Left running by agents that have quit")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onStopAll) {
                    Text(count == 1 ? "Stop" : "Stop all")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isHovering ? Color.destructiveRed(colorScheme) : .primary)
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .animation(Timing.hover, value: isHovering)
            }
            .padding(.horizontal, Spacing.rowH)
            .padding(.top, 12)
            .padding(.bottom, 2)
        }
    }
}
