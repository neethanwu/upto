import SwiftUI

enum PopoverTab: String, CaseIterable {
    case services = "Services"
    case servers = "Servers"
    case usage = "Usage"
}

struct StatusPopoverView: View {
    var monitor: StatusMonitor
    var serverMonitor: ServerMonitor
    var usageMonitor: UsageMonitor
    @State private var showingAddForm = false
    @State private var refreshAngle: Double = 0
    @State private var isVisible = false
    @State private var selectedTab: PopoverTab = .services
    @State private var selectedRange: UsageRange = UsageRange.options[0]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Divider().opacity(0.5).padding(.horizontal, 14)

            ZStack {
                switch selectedTab {
                case .services:
                    serviceContent
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(x: -8)),
                            removal: .opacity.combined(with: .offset(x: 8))
                        ))
                case .servers:
                    ServerListView(monitor: serverMonitor)
                        .transition(.opacity)
                case .usage:
                    UsageListView(monitor: usageMonitor, range: selectedRange)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(x: 8)),
                            removal: .opacity.combined(with: .offset(x: -8))
                        ))
                }
            }
            .animation(.easeOut(duration: 0.2), value: selectedTab)

            Divider().opacity(0.5).padding(.horizontal, 14)
            footer
        }
        .frame(width: Spacing.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            PopoverBackground { isVisible in
                self.isVisible = isVisible
                updateMonitors()
            }
        }
        .onChange(of: selectedTab) { updateMonitors() }
    }

    /// Each monitor works at full pace only while its own tab is on screen.
    private func updateMonitors() {
        monitor.setVisible(isVisible && selectedTab == .services)
        serverMonitor.setVisible(isVisible && selectedTab == .servers)
        usageMonitor.setVisible(isVisible && selectedTab == .usage)
    }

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
                if selectedTab == .services, let lastChecked = monitor.lastRefreshTime {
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
                    switch selectedTab {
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
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 5) {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: selectedTab == tab ? .semibold : .regular))
                                .foregroundStyle(selectedTab == tab ? .primary : .secondary)

                            if tab == .servers, serverMonitor.servers.count > 0 {
                                Text("\(serverMonitor.servers.count)")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .frame(width: 16, height: 16)
                                    .background(
                                        Circle().fill(Color.accentBlue(colorScheme))
                                    )
                            }
                        }

                        Rectangle()
                            .fill(selectedTab == tab ? Color.primary : .clear)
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
            switch selectedTab {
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
                        selectedRange = range
                    }
                } label: {
                    Text(range.label)
                        .font(.system(size: 11, weight: selectedRange == range ? .semibold : .regular))
                        .foregroundStyle(selectedRange == range ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            selectedRange == range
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

// MARK: - Logo Mark (Triangle)

struct LogoMark: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            // Map 72-unit viewBox to actual size
            let s = min(size.width, size.height)
            let scale = s / 72.0
            let primaryColor = colorScheme == .dark
                ? Color(red: 0xF5/255, green: 0xF5/255, blue: 0xF7/255)
                : Color(red: 0x1D/255, green: 0x1D/255, blue: 0x1F/255)

            // Up triangle (left) — full opacity
            let upPath = Path { p in
                p.move(to: CGPoint(x: 22 * scale, y: 14 * scale))
                p.addLine(to: CGPoint(x: 40 * scale, y: 42 * scale))
                p.addLine(to: CGPoint(x: 4 * scale, y: 42 * scale))
                p.closeSubpath()
            }
            context.fill(upPath, with: .color(primaryColor))

            // Down triangle (right) — muted
            let downPath = Path { p in
                p.move(to: CGPoint(x: 50 * scale, y: 58 * scale))
                p.addLine(to: CGPoint(x: 32 * scale, y: 30 * scale))
                p.addLine(to: CGPoint(x: 68 * scale, y: 30 * scale))
                p.closeSubpath()
            }
            context.fill(downPath, with: .color(primaryColor.opacity(0.25)))
        }
    }
}

// MARK: - Refresh Icon (Pier-style)

struct RefreshIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    private var iconColor: Color {
        colorScheme == .dark
            ? Color(red: 0x98/255, green: 0x98/255, blue: 0x9D/255)
            : Color(red: 0x86/255, green: 0x86/255, blue: 0x8B/255)
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 16, size.height / 16)
            context.scaleBy(x: scale, y: scale)

            let shading = GraphicsContext.Shading.color(iconColor)
            let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)

            context.stroke(
                Path { p in
                    p.addArc(center: CGPoint(x: 8, y: 8), radius: 6,
                             startAngle: .degrees(180), endAngle: .degrees(316),
                             clockwise: false)
                }, with: shading, style: stroke)

            context.stroke(
                Path { p in
                    p.addArc(center: CGPoint(x: 8, y: 8), radius: 6,
                             startAngle: .degrees(0), endAngle: .degrees(136),
                             clockwise: false)
                }, with: shading, style: stroke)

            context.stroke(
                Path { p in
                    p.move(to: CGPoint(x: 12, y: 2))
                    p.addLine(to: CGPoint(x: 13, y: 4))
                    p.addLine(to: CGPoint(x: 11, y: 4.5))
                }, with: shading, style: stroke)

            context.stroke(
                Path { p in
                    p.move(to: CGPoint(x: 4, y: 14))
                    p.addLine(to: CGPoint(x: 3, y: 12))
                    p.addLine(to: CGPoint(x: 5, y: 11.5))
                }, with: shading, style: stroke)
        }
    }
}
