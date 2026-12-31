import SwiftUI

struct ServerRowView: View {
    let server: DevServer
    let onOpen: () -> Void
    let onStop: () -> Void
    var staggerIndex: Int = 0
    var now: Date = Date()

    @State private var isHovering = false
    @State private var isStopping = false
    @State private var appeared = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            // Port column (68pt fixed)
            HStack(spacing: 6) {
                StatusDot(color: server.isLeftBehind ? .statusOrange : .statusGreen(colorScheme))

                Text(":\(String(server.port))")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .tracking(-0.3)
            }
            .frame(width: 68, alignment: .leading)

            // Info column
            VStack(alignment: .leading, spacing: 2) {
                Text(server.projectName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if server.gitBranch != nil || server.startedBy != nil {
                    HStack(spacing: 4) {
                        if let agent = server.startedBy {
                            AgentLogo(agent: agent)
                                .frame(width: 11, height: 11)
                                .help("Started by \(agent.name)")
                        } else {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .medium))
                        }
                        Text(server.gitBranch ?? server.startedBy?.name ?? "")
                            .font(.system(size: 10, design: .monospaced))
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
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .opacity(isHovering ? 0 : 1)

                HStack(spacing: 3) {
                    ServerActionButton(label: "Stop", style: .stop) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            isStopping = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            onStop()
                        }
                    }
                    ServerActionButton(label: "Open", style: .open, action: onOpen)
                }
                .opacity(isHovering ? 1 : 0)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(isHovering ? Color.hoverBackground(colorScheme) : .clear)
        // Stopping: slide left + fade out
        .opacity(isStopping ? 0 : 1.0)
        .offset(x: isStopping ? -20 : 0)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        // Staggered entrance
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 4)
        .onAppear {
            withAnimation(.easeOut(duration: 0.3).delay(Double(staggerIndex) * 0.05)) {
                appeared = true
            }
        }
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
                .font(.system(size: 11))
                .foregroundStyle(isHovering ? hoverColor : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isHovering
                        ? hoverColor.opacity(colorScheme == .dark ? 0.1 : 0.06)
                        : .clear,
                    in: RoundedRectangle(cornerRadius: 5)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}
