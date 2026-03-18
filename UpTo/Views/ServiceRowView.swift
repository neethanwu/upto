import SwiftUI

struct ServiceRowView: View {
    let service: MonitoredService
    let onDelete: () -> Void
    var staggerIndex: Int = 0

    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var isPulsing = false
    @State private var appeared = false
    @State private var justRefreshed = false

    private var statusColor: Color {
        switch service.overallStatus {
        case .operational: .statusGreen(colorScheme)
        case .degraded: .orange
        case .majorOutage: .destructiveRed(colorScheme)
        case .unknown: .gray
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // Status dot with pulse + refresh flash
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
                .scaleEffect(isPulsing ? 1.35 : 1.0)
                .scaleEffect(justRefreshed ? 1.8 : 1.0)
                .opacity(isPulsing ? 0.7 : 1.0)
                .animation(
                    .easeInOut(duration: 1.2).repeatForever(autoreverses: true),
                    value: isPulsing
                )
                .animation(.easeOut(duration: 0.3), value: service.overallStatus)
                .animation(.easeOut(duration: 0.4), value: justRefreshed)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(service.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(service.overallStatus.label)
                        .font(.system(size: 10))
                        .foregroundStyle(statusColor.opacity(0.8))
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.3), value: service.overallStatus)
                }

                Text(shortURL(service.statusPageURL))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            // Action buttons on hover
            HStack(spacing: 3) {
                RowActionButton(label: "Open", style: .open) {
                    if let url = URL(string: service.statusPageURL) {
                        openURL(url)
                    }
                }

                RowActionButton(label: "Delete", style: .delete) {
                    onDelete()
                }
            }
            .opacity(isHovering ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: isHovering)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(
            isHovering ? Color.hoverBackground(colorScheme) : .clear
        )
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        // Staggered entrance
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 4)
        .onAppear {
            isPulsing = true
            withAnimation(.easeOut(duration: 0.3).delay(Double(staggerIndex) * 0.05)) {
                appeared = true
            }
        }
        // Brief dot flash when data refreshes
        .onChange(of: service.lastChecked) { _, _ in
            justRefreshed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                justRefreshed = false
            }
        }
    }

    private func shortURL(_ urlString: String) -> String {
        guard let url = URL(string: urlString),
              let host = url.host else { return urlString }
        return host
    }
}

// MARK: - Row Action Button

private enum RowActionStyle {
    case open, delete
}

private struct RowActionButton: View {
    let label: String
    let style: RowActionStyle
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var hoverColor: Color {
        switch style {
        case .open:
            return .accentColor
        case .delete:
            return .destructiveRed(colorScheme)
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
