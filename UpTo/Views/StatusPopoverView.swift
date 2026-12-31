import Observation
import SwiftUI

enum PopoverTab: String, CaseIterable {
    case agents = "Agents"
    case usage = "Usage"
    case servers = "Servers"
    case services = "Services"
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Divider().opacity(0.5).padding(.horizontal, 14)

            ZStack {
                switch selection.tab {
                case .agents: AgentListView(monitor: agentMonitor).transition(.opacity)
                case .usage: UsageListView(monitor: usageMonitor, range: selection.range).transition(.opacity)
                case .servers: ServerListView(monitor: serverMonitor).transition(.opacity)
                case .services: serviceContent.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: selection.tab)

            Divider().opacity(0.5).padding(.horizontal, 14)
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
            HStack(spacing: 5) {
                LogoMark()
                    .frame(width: 24, height: 18)
                Text("upto")
                    .font(.system(size: 14, weight: .bold))
            }

            Spacer()

            HStack(spacing: 4) {
                if selection.tab == .services, let lastChecked = monitor.lastRefreshTime {
                    TimelineView(.everyMinute) { _ in
                        Text(relativeTime(lastChecked))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                HeaderButton {
                    withAnimation(.linear(duration: 0.5)) {
                        refreshAngle += 360
                    }
                    switch selection.tab {
                    case .agents:
                        agentMonitor.refresh()
                    case .services:
                        monitor.refresh()
                    case .servers:
                        serverMonitor.refresh()
                    case .usage:
                        usageMonitor.refresh()
                    }
                } label: {
                    RefreshIcon()
                        .frame(width: 13, height: 13)
                        .rotationEffect(.degrees(refreshAngle))
                }

                HeaderButton {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(PopoverTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        selection.tab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 5) {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: selection.tab == tab ? .semibold : .regular))
                                .foregroundStyle(selection.tab == tab ? .primary : .secondary)

                            if tab == .agents, agentMonitor.waitingCount > 0 {
                                Text("\(agentMonitor.waitingCount)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(minWidth: 15, minHeight: 15)
                                    .background(Color.statusOrange, in: Capsule())
                                    .accessibilityLabel("\(agentMonitor.waitingCount) waiting")
                            }
                        }

                        Rectangle()
                            .fill(selection.tab == tab ? Color.primary : .clear)
                            .frame(height: 1.5)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Service Content

    @ViewBuilder
    private var serviceContent: some View {
        if monitor.services.isEmpty {
            emptyState(title: "No services", subtitle: "Add a status page to monitor")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(monitor.services.enumerated()), id: \.element.id) { index, service in
                        ServiceRowView(service: service, onDelete: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                monitor.removeService(id: service.id)
                            }
                        }, staggerIndex: index)
                    }
                }
            }
            .frame(maxHeight: 380)
        }
    }

    private func emptyState(title: String, subtitle: String) -> EmptyStateView {
        EmptyStateView(title: title, subtitle: subtitle)
    }

    // MARK: - Footer (adapts per tab)

    private var footer: some View {
        ZStack {
            switch selection.tab {
            case .services:
                // Add Service button
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add Service")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .opacity(showingAddForm ? 0 : 1)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showingAddForm = true
                    }
                }

                // Add form
                AddServiceView(monitor: monitor, isShowing: $showingAddForm)
                    .opacity(showingAddForm ? 1 : 0)
                    .allowsHitTesting(showingAddForm)

            case .servers:
                HStack(spacing: 5) {
                    Text(serverCountText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

            case .usage:
                usageFooter

            case .agents:
                Toggle(isOn: Bindable(agentMonitor).alertsEnabled) {
                    Text("Alert me when an agent needs me")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(.accentBlue(colorScheme))
            }
        }
        .frame(height: 32)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .animation(.easeOut(duration: 0.2), value: showingAddForm)
    }

    private var usageFooter: some View {
        HStack(spacing: 0) {
            ForEach(UsageRange.options, id: \.self) { range in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        selection.range = range
                    }
                } label: {
                    Text(range.label)
                        .font(.system(size: 11, weight: selection.range == range ? .semibold : .regular))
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
