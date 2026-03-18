import SwiftUI

struct ServerRowView: View {
    let server: DevServer
    let onOpen: () -> Void
    let onKill: () -> Void
    var staggerIndex: Int = 0

    @State private var isHovering = false
    @State private var isPulsing = false
    @State private var isKilling = false
    @State private var appeared = false
    @State private var now = Date()
    @Environment(\.colorScheme) private var colorScheme

    private let uptimeTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var statusGreen: Color { .statusGreen(colorScheme) }

    private var pulseMinOpacity: Double {
        colorScheme == .dark ? 0.3 : 0.5
    }

    var body: some View {
        HStack(spacing: 10) {
            // Port column (68pt fixed)
            HStack(spacing: 6) {
                Circle()
                    .fill(statusGreen)
                    .frame(width: 6, height: 6)
                    .opacity(isPulsing ? pulseMinOpacity : 1.0)
                    .animation(
                        .easeInOut(duration: 1.5).repeatForever(autoreverses: true),
                        value: isPulsing
                    )

                Text(":\(String(server.port))")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .tracking(-0.3)
            }
            .frame(width: 68, alignment: .leading)

            // Info column
            VStack(alignment: .leading, spacing: 2) {
                Text(server.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let branch = server.gitBranch {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 10, weight: .medium))

                        Text(branch)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right column: uptime or actions
            ZStack {
                Text(TimeFormatter.format(now.timeIntervalSince(server.startTime)))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: Int(now.timeIntervalSince(server.startTime)))
                    .opacity(isHovering ? 0 : 1)
                    .onReceive(uptimeTimer) { now = $0 }

                HStack(spacing: 3) {
                    ServerActionButton(label: "Kill", style: .kill) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            isKilling = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            onKill()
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
        // Kill: slide left + fade out
        .opacity(isKilling ? 0 : 1.0)
        .offset(x: isKilling ? -20 : 0)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        // Staggered entrance
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 4)
        .onAppear {
            isPulsing = true
            withAnimation(.easeOut(duration: 0.3).delay(Double(staggerIndex) * 0.05)) {
                appeared = true
            }
        }
    }
}

// MARK: - Server Action Button

private enum ServerActionStyle {
    case kill, open
}

private struct ServerActionButton: View {
    let label: String
    let style: ServerActionStyle
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var hoverColor: Color {
        switch style {
        case .kill:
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
