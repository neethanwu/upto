import Observation
import SwiftUI

enum PopoverTab: String, CaseIterable {
    case agents = "Agents"
    case usage = "Usage"
    case servers = "Servers"
    case status = "Status"
}

/// What was last looked at. Kept outside the popover, which starts afresh every time it opens.
@MainActor
@Observable
final class PopoverSelection {
    var tab: PopoverTab = .agents
    var range: UsageRange = UsageRange.options[0]
}

struct StatusPopoverView: View {
    let monitors: Monitors
    @Bindable var selection: PopoverSelection
    @State private var showingAddForm = false
    @State private var refreshAngle: Double = 0
    @Namespace private var underline
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Switcher(selection: $selection.tab) { tab in
                switch tab {
                case .agents: AgentListView(monitor: agentMonitor)
                case .usage: UsageListView(monitor: usageMonitor, range: selection.range)
                case .servers: ServerListView(monitor: serverMonitor)
                case .status: serviceContent
                }
            }
            footer
        }
        .frame(width: Spacing.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var monitor: StatusMonitor { monitors.services }
    private var serverMonitor: ServerMonitor { monitors.servers }
    private var usageMonitor: UsageMonitor { monitors.usage }
    private var agentMonitor: AgentMonitor { monitors.agents }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                LogoMark()
                    .frame(width: 20, height: 20)
                Text("upto")
                    .font(.brand)
                if let release = monitors.updates.newer { UpdateLink(updates: monitors.updates, release: release) }
            }

            Spacer()

            HStack(spacing: 2) {
                if selection.tab == .status, let lastChecked = monitor.lastRefreshTime {
                    TimelineView(.everyMinute) { _ in
                        Text(relativeTime(lastChecked))
                            .font(.small)
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 4)
                    }
                }

                HeaderButton {
                    withAnimation(Timing.refreshSpin) {
                        refreshAngle += 360
                    }
                    switch selection.tab {
                    case .agents:
                        agentMonitor.refresh()
                    case .status:
                        monitor.refresh()
                    case .servers:
                        serverMonitor.refresh()
                    case .usage:
                        usageMonitor.refresh()
                    }
                } label: {
                    RefreshIcon()
                        .frame(width: 14, height: 14)
                        .rotationEffect(.degrees(refreshAngle))
                }

                HeaderButton {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .padding(.trailing, -8) // the cross, not its button, ends where the rows end
        }
        .padding(.horizontal, Spacing.rowH)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(PopoverTab.allCases, id: \.self) { tab in
                TabButton(
                    title: tab.rawValue, badge: tab == .agents ? agentMonitor.waitingCount : 0,
                    isActive: selection.tab == tab, underline: underline
                ) { withAnimation(Timing.resize) { selection.tab = tab } }
            }
        }
        .padding(.horizontal, Spacing.rowH)
        .padding(.bottom, 6)
    }

    // MARK: - Service Content

    @ViewBuilder
    private var serviceContent: some View {
        if monitor.services.isEmpty {
            EmptyStateView(title: "No services", subtitle: "Add a status page to monitor")
        } else {
            RowList {
                ForEach(monitor.services) { service in
                    ServiceRowView(service: service, onDelete: { monitor.removeService(id: service.id) })
                }
            }
        }
    }

    // MARK: - Footer (adapts per tab)

    private var footer: some View {
        Switcher(selection: $selection.tab) { tab in
            ZStack {
                switch tab {
                case .status:
                    // Add Service button
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Add Service")
                            .font(.action)
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .opacity(showingAddForm ? 0 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Timing.stateChange) {
                            showingAddForm = true
                        }
                    }

                    // Add form
                    AddServiceView(monitor: monitor, isShowing: $showingAddForm)
                        .opacity(showingAddForm ? 1 : 0)
                        .allowsHitTesting(showingAddForm)

                case .servers:
                    Text(serverCountText)
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                case .usage:
                    usageFooter

                case .agents:
                    Toggle(isOn: Bindable(agentMonitor).alertsEnabled) {
                        Text("Alert me when an agent needs me")
                            .font(.rowDetail)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.accentBlue(colorScheme))
                }
            }
            .frame(height: 32)
        }
        .padding(.horizontal, Spacing.rowH)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var usageFooter: some View {
        HStack(spacing: 0) {
            ForEach(UsageRange.options, id: \.self) { range in
                Button {
                    selection.range = range
                } label: {
                    Text(range.label)
                        .font(.system(size: 12, weight: selection.range == range ? .semibold : .regular))
                        .foregroundStyle(selection.range == range ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            selection.range == range
                                ? Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.07)
                                : .clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03))
        )
    }

    private var serverCountText: String {
        let count = serverMonitor.servers.count
        switch count {
        case 0: return "No servers"
        case 1: return "1 server"
        default: return "\(count) servers"
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        if seconds < 60 { return "<1m ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        let hours = seconds / 3600
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        if days == 1 { return "yesterday" }
        if days < 30 { return "\(days)d ago" }
        return Self.shortDateFormatter.string(from: date)
    }
}

// MARK: - Tab

private struct TabButton: View {
    let title: String
    let badge: Int
    let isActive: Bool
    /// Shared by all tabs, so the line slides from one to the next.
    let underline: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.tab(isActive: isActive))
                    .foregroundStyle(isActive || isHovering ? .primary : .secondary)
                    .fixedSize()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Color.statusOrange, in: Capsule())
                        .accessibilityLabel("\(badge) waiting")
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .overlay(alignment: .bottom) {
                if isActive {
                    Rectangle()
                        .fill(.primary.opacity(0.5))
                        .frame(height: 1)
                        .matchedGeometryEffect(id: "underline", in: underline)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(Timing.hover, value: isHovering)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Update

/// Says that there is a newer version, and installs it on a click. If this copy can't do that,
/// or it failed, the page opens from which it can be downloaded.
private struct UpdateLink: View {
    let updates: UpdateChecker
    let release: UpdateChecker.Release
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        if updates.isInstalling {
            Text("Updating…").font(.small).foregroundStyle(.secondary)
        } else {
            Button {
                Task {
                    await updates.install()
                    openURL(UpdateChecker.Release.page)
                }
            } label: {
                Text(updates.canInstall ? "Update to \(release.version)" : "\(release.version) available")
                    .font(.small)
                    .foregroundStyle(Color.accentBlue(colorScheme))
                    .underline(isHovering)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help(updates.canInstall ? "Installs upto \(release.version) and starts it again" : "Shows where to get upto \(release.version)")
        }
    }
}

// MARK: - Header Button

struct HeaderButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var hoverOpacity: Double {
        colorScheme == .dark ? 0.06 : 0.05
    }

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(
                    isHovering ? Color.primary.opacity(hoverOpacity) : .clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}

// MARK: - Logo Mark

struct LogoMark: View {
    var body: some View {
        ZStack {
            LogoTriangle(corners: [(22, 14), (40, 42), (4, 42)]).fill(.primary)
            LogoTriangle(corners: [(50, 58), (32, 30), (68, 30)]).fill(.primary.opacity(0.25))
        }
    }
}

/// One triangle of the logo, in the 72-unit square it was drawn in.
private struct LogoTriangle: Shape {
    let corners: [(CGFloat, CGFloat)]

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 72
        var path = Path()
        path.addLines(corners.map { CGPoint(x: $0.0 * scale, y: $0.1 * scale) })
        path.closeSubpath()
        return path
    }
}

// MARK: - Refresh Icon (Pier-style)

struct RefreshIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: 8, y: 8)
        for (start, end) in [(180.0, 316.0), (0.0, 136.0)] {
            path.move(to: CGPoint(x: 8 + 6 * cos(start * .pi / 180), y: 8 + 6 * sin(start * .pi / 180)))
            path.addArc(center: center, radius: 6, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
        }
        path.addLines([CGPoint(x: 12, y: 2), CGPoint(x: 13, y: 4), CGPoint(x: 11, y: 4.5)])
        path.addLines([CGPoint(x: 4, y: 14), CGPoint(x: 3, y: 12), CGPoint(x: 5, y: 11.5)])
        let scale = min(rect.width, rect.height) / 16
        return path
            .strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}
