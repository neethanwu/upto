import SwiftUI

struct ServerRowView: View {
    let server: DevServer
    let onOpen: () -> Void
    let onStop: () -> Void
    var now: Date = Date()

    @State private var isHovering = false
    @State private var isStopping = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: Spacing.gap) {
            // Wide enough for five digits, so the names line up.
            HStack(spacing: 8) {
                StatusDot(color: server.isLeftBehind ? .statusOrange : .statusGreen(colorScheme))

                Text(":\(String(server.port))")
                    .font(.port)
                    .tracking(-0.3)
            }
            .frame(width: 76, alignment: .leading)

            // Info column
            VStack(alignment: .leading, spacing: 2) {
                Text(server.projectName)
                    .font(.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if server.gitBranch != nil || server.startedBy != nil {
                    HStack(spacing: 5) {
                        if let agent = server.startedBy {
                            AgentLogo(agent: agent)
                                .frame(width: 13, height: 13)
                                .help("Started by \(agent.name)")
                        } else {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .medium))
                        }
                        Text(server.gitBranch ?? server.startedBy?.name ?? "")
                            .font(.smallData)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right column: uptime or actions
            ZStack(alignment: .trailing) {
                Text(TimeFormatter.format(now.timeIntervalSince(server.startTime)))
                    .font(.data)
                    .foregroundStyle(.secondary)
                    .opacity(isHovering ? 0 : 1)

                HStack(spacing: 3) {
                    ServerActionButton(label: "Stop", style: .stop) {
                        withAnimation(Timing.stateChange) { isStopping = true } completion: { onStop() }
                    }
                    ServerActionButton(label: "Open", style: .open, action: onOpen)
                }
                .opacity(isHovering ? 1 : 0)
            }
        }
        .padding(.vertical, Spacing.rowV)
        .padding(.horizontal, Spacing.rowH)
        .rowHighlight(isHovering)
        .opacity(isStopping ? 0 : 1)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Server Action Button

private enum ServerActionStyle {
    case stop, open
}

private struct ServerActionButton: View {
    let label: String
    let style: ServerActionStyle
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var hoverColor: Color {
        switch style {
        case .stop:
            return .destructiveRed(colorScheme)
        case .open:
            return .accentColor
        }
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.rowDetail)
                .foregroundStyle(isHovering ? hoverColor : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isHovering
                        ? hoverColor.opacity(colorScheme == .dark ? 0.1 : 0.06)
                        : .clear,
                    in: RoundedRectangle(cornerRadius: Radius.action)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}
