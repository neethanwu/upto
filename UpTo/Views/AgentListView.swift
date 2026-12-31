import SwiftUI

struct AgentListView: View {
    var monitor: AgentMonitor
    @State private var showsIdle: Bool

    init(monitor: AgentMonitor, showsIdle: Bool = false) {
        self.monitor = monitor
        _showsIdle = State(initialValue: showsIdle)
    }

    var body: some View {
        if monitor.active.isEmpty && monitor.idle.isEmpty {
            EmptyStateView(title: "No agents open", subtitle: "Sessions of your coding agents appear here")
        } else {
            TimelineView(.periodic(from: .now, by: 20)) { timeline in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(monitor.active) { row($0, now: timeline.date) }
                        if !monitor.idle.isEmpty {
                            IdleHeader(count: monitor.idle.count, isExpanded: $showsIdle)
                            if showsIdle { ForEach(monitor.idle) { row($0, now: timeline.date) } }
                        }
                    }
                    .animation(Timing.stateChange, value: monitor.active.map(\.id))
                }
                .frame(maxHeight: Spacing.contentMaxHeight)
            }
        }
    }

    private func row(_ session: AgentSession, now: Date) -> some View {
        AgentRowView(session: session, now: now) { monitor.show(session) }
    }
}

private struct IdleHeader: View {
    let count: Int
    @Binding var isExpanded: Bool
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            withAnimation(Timing.stateChange) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                Circle().fill(.secondary).frame(width: 6, height: 6).frame(width: 20)
                Text("\(count) idle").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, Spacing.rowH)
            .padding(.vertical, Spacing.rowV)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovering ? Color.hoverBackground(colorScheme) : .clear)
        .onHover { isHovering = $0 }
        .animation(Timing.hover, value: isHovering)
        .accessibilityHint(isExpanded ? "Hides idle sessions" : "Shows idle sessions")
    }
}

struct AgentRowView: View {
    let session: AgentSession
    let now: Date
    let onShow: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onShow) {
            HStack(spacing: 10) {
                AgentLogo(agent: session.agent)
                    .frame(width: 20, height: 20)
                    .clipShape(CornerGap(size: presence == nil ? 0 : 9), style: FillStyle(eoFill: true))
                    .overlay(alignment: .bottomTrailing) {
                        if let presence { StatusDot(color: presence).padding(1.5).offset(x: 3, y: 3) }
                    }

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.project)
                        .font(.system(size: 13, weight: .semibold))
                    Text(session.title ?? session.agent.name)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    status
                    if let context = session.context { ContextGauge(context: context) }
                }
                .fixedSize()
            }
            .padding(.horizontal, Spacing.rowH)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovering ? Color.hoverBackground(colorScheme) : .clear)
        .onHover { isHovering = $0 }
        .animation(Timing.hover, value: isHovering)
        .help(session.folder ?? session.agent.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDescription)
        .accessibilityHint("Brings its window to the front")
        .accessibilityAddTraits(.isButton)
    }

    /// Orange: waiting for you. Green: at work.
    private var presence: Color? {
        switch session.state {
        case .needsYou: .statusOrange
        case .working: .statusGreen(colorScheme)
        case .idle, .unknown: nil
        }
    }

    private var age: String? { session.since.map { TimeFormatter.format(max(now.timeIntervalSince($0), 0)) } }

    @ViewBuilder
    private var status: some View {
        if session.state == .needsYou {
            Text(["Needs you", age].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.attention(colorScheme))
        } else if let age {
            Text(age)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private var spokenDescription: String {
        let state = switch session.state {
        case .needsYou: "needs you"
        case .working: "working"
        case .idle: "idle"
        case .unknown: "open"
        }
        let context = session.context?.fraction.map { "context \($0.formatted(.percent.precision(.fractionLength(0)))) full" }
        return [session.project, session.agent.name, session.title, state, context].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Everything but a circle at the lower right, so a dot there stands clear of the logo.
private struct CornerGap: Shape {
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addEllipse(in: CGRect(x: rect.maxX + 3 - size, y: rect.maxY + 3 - size, width: size, height: size))
        return path
    }
}

/// How full the conversation is, or only its size when the limit isn't known.
private struct ContextGauge: View {
    let context: AgentSession.Context
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            if let fraction = context.fraction {
                Meter(value: fraction, isAlarming: context.isNearlyFull)
                    .frame(width: 28, height: 3)
                Text(fraction, format: .percent.precision(.fractionLength(0)))
            } else {
                Text(CompactNumberFormatter.format(context.tokens))
            }
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(context.isNearlyFull ? Color.attention(colorScheme) : .secondary)
        .help(help)
    }

    private var help: String {
        let used = "Context: \(CompactNumberFormatter.format(context.tokens))"
        return context.limit.map { "\(used) of about \(CompactNumberFormatter.format($0)) tokens" } ?? "\(used) tokens"
    }
}
