import SwiftUI

struct UsageRowView: View {
    let usage: AgentUsage
    let range: UsageRange

    @State private var isExpanded: Bool
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    init(usage: AgentUsage, range: UsageRange, isExpanded: Bool = false) {
        self.usage = usage
        self.range = range
        _isExpanded = State(initialValue: isExpanded)
    }

    private var totals: TokenCounts { usage.totals(in: range) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Timing.stateChange) { isExpanded.toggle() }
            } label: {
                summary
            }
            .buttonStyle(.plain)
            .background(isHovering ? Color.hoverBackground(colorScheme) : .clear)
            .onHover { isHovering = $0 }
            .animation(Timing.hover, value: isHovering)

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(usage.limits, id: \.minutes) { LimitView(limit: $0) }
                    UsageDetailView(
                        buckets: usage.buckets(in: range),
                        totals: totals,
                        sessions: usage.sessionCount(in: range),
                        isHourly: range.days == 1
                    )
                }
                .padding(.horizontal, Spacing.rowH)
                .padding(.top, 2)
                .padding(.bottom, 14)
                .transition(.opacity)
            }
        }
        .clipped()
    }

    private var summary: some View {
        HStack(spacing: 10) {
            AgentLogo(agent: usage.agent)
                .frame(width: 18, height: 18)

            Text(usage.agent.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            Spacer()

            // Only the limit closest to its end, and only when that is near.
            if !isExpanded, let limit = usage.limits.filter(\.isNearlyUsedUp).max(by: { $0.used < $1.used }) {
                Text(limit.used, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.attention(colorScheme))
                    .help("\(limit.name), \(limit.resetDescription)")
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(CompactNumberFormatter.format(totals.headline))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(totals.isZero ? .tertiary : .primary)
                Text("tokens")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.vertical, Spacing.rowV)
        .padding(.horizontal, Spacing.rowH)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(usage.agent.name), \(totals.headline) tokens, \(range.label)")
        .accessibilityHint(isExpanded ? "Hides details" : "Shows details")
    }
}

// MARK: - Limits

private struct LimitView: View {
    let limit: UsageLimit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                Text(limit.name)
                Spacer()
                Text(limit.used, format: .percent.precision(.fractionLength(0)))
                    .monospaced()
                    .foregroundStyle(limit.isNearlyUsedUp ? Color.attention(colorScheme) : .primary)
                Text(" · \(limit.resetDescription)")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            Meter(value: limit.used, isAlarming: limit.isNearlyUsedUp)
                .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
    }
}

extension UsageLimit {
    /// "resets 14:30" today, "resets Mon" within a week, "resets Jan 12" after that.
    var resetDescription: String { resetDescription(now: Date(), calendar: .current) }

    func resetDescription(now: Date, calendar: Calendar) -> String {
        let format: Date.FormatStyle = if calendar.isDate(resetsAt, inSameDayAs: now) {
            .dateTime.hour().minute()
        } else if resetsAt.timeIntervalSince(now) < 6 * 86_400 {
            .dateTime.weekday()
        } else {
            .dateTime.month().day()
        }
        return "resets \(resetsAt.formatted(format))"
    }
}

// MARK: - Details

private struct UsageDetailView: View {
    let buckets: [UsageBucket]
    let totals: TokenCounts
    let sessions: Int
    let isHourly: Bool

    @State private var hovered: Int?
    @Environment(\.colorScheme) private var colorScheme

    /// The hovered bar's numbers, or the whole period's.
    private var shown: TokenCounts {
        hovered.flatMap { buckets.indices.contains($0) ? buckets[$0].tokens : nil } ?? totals
    }

    var body: some View {
        if totals.isZero {
            Text("No usage in this period")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                caption
                UsageBars(buckets: buckets, hovered: $hovered)
                    .frame(height: 64)
                figures
            }
        }
    }

    private var caption: some View {
        HStack {
            Text(captionText)
            Spacer()
            Text(sessions == 1 ? "1 session" : "\(sessions) sessions")
                .monospacedDigit()
                .opacity(hovered == nil ? 1 : 0)
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
    }

    private var captionText: String {
        if let hovered, buckets.indices.contains(hovered) {
            let start = buckets[hovered].start
            guard isHourly else { return start.formatted(.dateTime.weekday().month().day()) }
            return (start..<start.addingTimeInterval(3600)).formatted(.interval.hour())
        }
        guard !isHourly, let first = buckets.first?.start, let last = buckets.last?.start else { return "Today, by hour" }
        return "\(first.formatted(.dateTime.month().day())) – \(last.formatted(.dateTime.month().day()))"
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: 0) {
            Figure(label: "Input", value: shown.newInput, color: .accentBlue(colorScheme))
                .help("Input the model had not seen before")
            Spacer()
            Figure(label: "Output", value: shown.output, color: .statusGreen(colorScheme))
                .help("Everything the model wrote, including its reasoning")
            Spacer()
            Figure(label: "Cache reads", value: shown.cacheRead, color: nil)
                .help("Earlier context sent again with each request. Not part of the total or the chart.")
        }
    }
}

private struct Figure: View {
    let label: String
    let value: Int64
    /// The matching bar colour, or nil if the figure isn't in the chart.
    let color: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let color { Circle().fill(color).frame(width: 6, height: 6) }
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(CompactNumberFormatter.format(value))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chart

/// Stacked bars, one per hour or day. Bars compare amounts honestly; a smoothed line would
/// invent values between days and hide the days without any activity.
///
/// Made of shapes: `Canvas` draws with Metal, which takes about 280 MB the moment it appears.
private struct UsageBars: View {
    let buckets: [UsageBucket]
    @Binding var hovered: Int?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let hovered {
                    bars { $0 != hovered }.opacity(0.35)
                    bars { $0 == hovered }
                } else {
                    bars { _ in true }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let index = Int(point.x / geometry.size.width * CGFloat(buckets.count))
                    hovered = min(max(index, 0), buckets.count - 1)
                case .ended:
                    hovered = nil
                }
            }
        }
        .onChange(of: buckets.count) { hovered = nil }
        .accessibilityHidden(true) // the figures below say the same
    }

    private func bars(_ isIncluded: @escaping @Sendable (Int) -> Bool) -> some View {
        ZStack {
            Bars(buckets: buckets, part: .empty, isIncluded: isIncluded).fill(.primary.opacity(0.15))
            Bars(buckets: buckets, part: .whole, isIncluded: isIncluded).fill(Color.accentBlue(colorScheme))
            Bars(buckets: buckets, part: .output, isIncluded: isIncluded).fill(Color.statusGreen(colorScheme))
        }
    }
}

private struct Bars: Shape {
    enum Part { case empty, whole, output }

    let buckets: [UsageBucket]
    let part: Part
    let isIncluded: @Sendable (Int) -> Bool

    func path(in rect: CGRect) -> Path {
        let peak = CGFloat(max(buckets.map(\.tokens.headline).max() ?? 0, 1))
        let slot = rect.width / CGFloat(buckets.count)
        let width = min(max(slot * 0.72, 2), 36)
        let radius = min(width / 4, 2.5)

        var path = Path()
        for (index, bucket) in buckets.enumerated() where isIncluded(index) {
            let left = rect.minX + slot * CGFloat(index) + (slot - width) / 2
            let total = bucket.tokens.headline
            guard total > 0 else {
                if part == .empty { path.addRect(CGRect(x: left, y: rect.maxY - 1, width: width, height: 1)) }
                continue
            }
            let height = max(CGFloat(total) / peak * rect.height, 2)
            let whole = Path(
                roundedRect: CGRect(x: left, y: rect.maxY - height, width: width, height: height), cornerRadius: radius
            )
            switch part {
            case .empty: break
            case .whole: path.addPath(whole)
            case .output:
                let share = CGFloat(bucket.tokens.output) / CGFloat(total)
                guard share > 0 else { break }
                path.addPath(whole.intersection(Path(
                    CGRect(x: left, y: rect.maxY - height, width: width, height: height * share)
                )))
            }
        }
        return path
    }
}
