import SwiftUI

struct ServiceRowView: View {
    let service: MonitoredService
    let onDelete: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var statusColor: Color {
        switch service.overallStatus {
        case .operational: .statusGreen(colorScheme)
        case .degraded: .statusOrange
        case .majorOutage: .destructiveRed(colorScheme)
        case .unknown: .gray
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.gap) {
            StatusDot(color: statusColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(service.name)
                        .font(.rowTitle)
                        .foregroundStyle(.primary)

                    Text(service.overallStatus.label)
                        .font(.rowDetail)
                        .foregroundStyle(service.overallStatus == .degraded ? .attention(colorScheme) : statusColor)
                        .animation(.easeOut(duration: 0.3), value: service.overallStatus)
                }

                Text(subtitle)
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(subtitle)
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
        .padding(.vertical, Spacing.rowV)
        .padding(.horizontal, Spacing.rowH)
        .rowHighlight(isHovering)
        .onHover { isHovering = $0 }
    }

    /// What is broken, if anything is; otherwise where the status comes from.
    private var subtitle: String {
        let affected = service.affectedComponents
        return affected.isEmpty ? shortURL(service.statusPageURL) : affected.joined(separator: ", ")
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
