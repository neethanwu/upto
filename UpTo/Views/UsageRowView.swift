import SwiftUI

struct UsageRowView: View {
    let usage: AgentUsage

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var hoverBgOpacity: Double {
        colorScheme == .dark ? 0.06 : 0.05
    }

    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0x0A/255, green: 0x84/255, blue: 0xFF/255)
            : Color(red: 0x00/255, green: 0x6E/255, blue: 0xE6/255)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Main row: icon + name (left), total (right)
            HStack(spacing: 10) {
                Image(systemName: usage.agentIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: 20)

                Text(usage.agentName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                Spacer()

                Text(CompactNumberFormatter.format(usage.totalTokens))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            // Expanded detail on hover
            if isHovering {
                HStack(spacing: 10) {
                    Spacer()
                        .frame(width: 20) // align with icon

                    HStack(spacing: 16) {
                        Label {
                            Text(CompactNumberFormatter.format(usage.inputOutput))
                                .font(.system(size: 11, design: .monospaced))
                        } icon: {
                            Text("I/O")
                                .font(.system(size: 10, weight: .medium))
                        }

                        Label {
                            Text(CompactNumberFormatter.format(usage.readWrite))
                                .font(.system(size: 11, design: .monospaced))
                        } icon: {
                            Text("R/W")
                                .font(.system(size: 10, weight: .medium))
                        }
                    }
                    .foregroundStyle(.tertiary)

                    Spacer()
                }
                .padding(.top, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(isHovering ? Color.primary.opacity(hoverBgOpacity) : .clear)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
