import SwiftUI

struct UsageRowView: View {
    let usage: AgentUsage
    let selectedRange: UsageRange
    var isLoading: Bool = false
    var parseProgress: Double = 1.0

    @State private var isExpanded = false
    @State private var isHovering = false
    @State private var showChart = false
    @State private var showMeta = false
    @Environment(\.colorScheme) private var colorScheme

    private var accentColor: Color { .accentBlue(colorScheme) }
    private var inputColor: Color { .accentBlue(colorScheme) }
    private var outputColor: Color { .statusGreen(colorScheme) }

    private var rangeTokens: Int64 { usage.tokens(in: selectedRange) }
    private var rangeInput: Int64 { usage.inputTokens(in: selectedRange) }
    private var rangeOutput: Int64 { usage.outputTokens(in: selectedRange) }

    private var canExpand: Bool { true } // Always expandable — shows loading state inside

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mainRow
                .contentShape(Rectangle())
                .onTapGesture {
                    if isExpanded {
                        // Collapse: hide immediately
                        showChart = false
                        showMeta = false
                        withAnimation(.easeOut(duration: 0.2)) {
                            isExpanded = false
                        }
                    } else {
                        // Expand: staggered reveal
                        withAnimation(.easeOut(duration: 0.2)) {
                            isExpanded = true
                        }
                        withAnimation(.easeOut(duration: 0.3).delay(0.05)) {
                            showChart = true
                        }
                        withAnimation(.easeOut(duration: 0.3).delay(0.15)) {
                            showMeta = true
                        }
                    }
                }

            // Progress bar — thin line under the header row
            if parseProgress < 1.0 {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.accentBlue(colorScheme).opacity(0.5))
                        .frame(width: geo.size.width * parseProgress, height: 2)
                }
                .frame(height: 2)
                .padding(.top, 6)
            }

            if isExpanded {
                expandedDetail
                    .padding(.top, parseProgress < 1.0 ? 4 : 8)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .clipped()
        .background(isHovering ? Color.hoverBackground(colorScheme) : .clear)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
    }

    // MARK: - Main Row

    private var mainRow: some View {
        HStack(spacing: 10) {
            Image(systemName: usage.agentIcon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(accentColor)
                .frame(width: 20)

            Text(usage.agentName)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            Spacer()

            if isLoading {
                ShimmerText()
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(CompactNumberFormatter.format(rangeTokens))
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .contentTransition(.numericText())
                    Text("tokens")
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
                .animation(.easeOut(duration: 0.3), value: rangeTokens)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.easeOut(duration: 0.12), value: isExpanded)
        }
    }

    // MARK: - Expanded Detail

    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isLoading {
                // Loading shimmer for the expanded detail
                expandedLoadingState
            } else {
                if usage.hasDailyData {
                    UsageChartView(
                        data: usage.daily(in: selectedRange),
                        totalInput: rangeInput,
                        totalOutput: rangeOutput,
                        inputColor: inputColor,
                        outputColor: outputColor
                    )
                    .opacity(showChart ? 1 : 0)
                }

                if usage.sessionCount != nil || usage.lastUpdated != nil {
                    VStack(alignment: .leading, spacing: 5) {
                        if let sessions = usage.sessionCount {
                            metadataRow(label: "Sessions", value: "\(sessions)")
                        }
                    }
                    .padding(.top, usage.hasDailyData ? 12 : 0)
                    .opacity(showMeta ? 1 : 0)
                }

                if let lastUpdated = usage.lastUpdated {
                    Text("Stats from \(Self.dateFormatter.string(from: lastUpdated))")
                        .font(.system(size: 9))
                        .foregroundStyle(.quaternary)
                        .padding(.top, 6)
                        .opacity(showMeta ? 1 : 0)
                }
            }
        }
    }

    private var expandedLoadingState: some View {
        VStack(spacing: 10) {
            // Chart skeleton
            ShimmerBlock(height: 80, cornerRadius: 6)
            // I/O summary skeleton
            HStack {
                ShimmerBlock(width: 90, height: 14, cornerRadius: 3)
                Spacer()
                ShimmerBlock(width: 90, height: 14, cornerRadius: 3)
            }
            // Metadata skeleton
            HStack {
                ShimmerBlock(width: 60, height: 12, cornerRadius: 3)
                Spacer()
                ShimmerBlock(width: 30, height: 12, cornerRadius: 3)
            }
            .padding(.top, 4)
        }
    }

    // MARK: - Helpers

    private func metadataRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()
}

// MARK: - Chart View (consistent height across all states)

struct UsageChartView: View {
    let data: [DailyTokens]
    let totalInput: Int64
    let totalOutput: Int64
    let inputColor: Color
    let outputColor: Color
    @State private var hoverIndex: Int? = nil
    @State private var drawProgress: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private let totalFixedHeight: CGFloat = 120

    var body: some View {
        VStack(spacing: 0) {
            if data.isEmpty {
                emptyView
            } else if data.count == 1 {
                singleDayView
            } else {
                multiDayView
            }
        }
        .frame(height: totalFixedHeight)
    }

    // MARK: - Empty

    private var emptyView: some View {
        VStack(spacing: 4) {
            Text("No activity in this period")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Single Day (big I/O numbers)

    private var singleDayView: some View {
        VStack(spacing: 8) {
            Text(shortDate(data[0].date))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            HStack(spacing: 24) {
                VStack(spacing: 3) {
                    Text(CompactNumberFormatter.format(data[0].inputTokens))
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                        .foregroundStyle(inputColor)
                        .contentTransition(.numericText())
                    Text("Input")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                VStack(spacing: 3) {
                    Text(CompactNumberFormatter.format(data[0].outputTokens))
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                        .foregroundStyle(outputColor)
                        .contentTransition(.numericText())
                    Text("Output")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .animation(.easeOut(duration: 0.3), value: data[0].inputTokens)
            .animation(.easeOut(duration: 0.3), value: data[0].outputTokens)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Multi-Day (line chart + I/O summary)

    private var multiDayView: some View {
        VStack(spacing: 6) {
            // Chart with draw-in animation
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    drawChart(context: context, size: size)
                }
                .mask(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: geo.size.width * drawProgress)
                    }
                }

                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                hoverIndex = indexForX(location.x, width: geo.size.width)
                            case .ended:
                                hoverIndex = nil
                            }
                        }
                }

                if let idx = hoverIndex, idx < data.count {
                    tooltip(for: data[idx])
                }
            }
            .onAppear {
                drawProgress = 0
                withAnimation(.easeOut(duration: 0.6)) {
                    drawProgress = 1
                }
            }
            .onChange(of: data.count) { _, _ in
                drawProgress = 0
                withAnimation(.easeOut(duration: 0.6)) {
                    drawProgress = 1
                }
            }

            // I/O summary with numeric transitions
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Circle().fill(inputColor).frame(width: 6, height: 6)
                    Text("Input")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(CompactNumberFormatter.format(totalInput))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(inputColor)
                        .contentTransition(.numericText())
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(outputColor).frame(width: 6, height: 6)
                    Text("Output")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(CompactNumberFormatter.format(totalOutput))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(outputColor)
                        .contentTransition(.numericText())
                }
            }
            .animation(.easeOut(duration: 0.3), value: totalInput)
            .animation(.easeOut(duration: 0.3), value: totalOutput)

            // Date labels
            HStack {
                Text(shortDate(data.first!.date))
                    .font(.system(size: 9))
                    .foregroundStyle(.quaternary)
                Spacer()
                Text(shortDate(data.last!.date))
                    .font(.system(size: 9))
                    .foregroundStyle(.quaternary)
            }
        }
    }

    // MARK: - Chart Drawing

    private func drawChart(context: GraphicsContext, size: CGSize) {
        guard data.count > 1 else { return }

        let maxVal = max(data.map(\.total).max() ?? 1, 1)
        let stepX = size.width / CGFloat(data.count - 1)

        let inputPoints = points(for: data.map(\.inputTokens), maxVal: maxVal, stepX: stepX, size: size)
        let outputPoints = points(for: data.map(\.outputTokens), maxVal: maxVal, stepX: stepX, size: size)

        // Draw gradient fills under curves
        drawGradientFill(context: context, points: inputPoints, size: size, color: inputColor)
        drawGradientFill(context: context, points: outputPoints, size: size, color: outputColor)

        // Draw smooth curves
        drawSmoothLine(context: context, points: inputPoints, color: inputColor)
        drawSmoothLine(context: context, points: outputPoints, color: outputColor)

        // Data point dots
        for (i, _) in data.enumerated() {
            let isHovered = hoverIndex == i
            let dotSize: CGFloat = isHovered ? 6 : 3
            let offset = dotSize / 2

            context.fill(
                Path(ellipseIn: CGRect(x: inputPoints[i].x - offset, y: inputPoints[i].y - offset, width: dotSize, height: dotSize)),
                with: .color(inputColor.opacity(isHovered ? 1 : 0.5))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: outputPoints[i].x - offset, y: outputPoints[i].y - offset, width: dotSize, height: dotSize)),
                with: .color(outputColor.opacity(isHovered ? 1 : 0.5))
            )
        }

        // Hover vertical line
        if let idx = hoverIndex, idx < data.count {
            let x = inputPoints[idx].x
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(.primary.opacity(0.15)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
        }
    }

    private func points(for values: [Int64], maxVal: Int64, stepX: CGFloat, size: CGSize) -> [CGPoint] {
        values.enumerated().map { i, val in
            CGPoint(
                x: CGFloat(i) * stepX,
                y: size.height - (CGFloat(val) / CGFloat(maxVal)) * (size.height * 0.85) - size.height * 0.05
            )
        }
    }

    // Catmull-Rom spline for smooth curves
    private func drawSmoothLine(context: GraphicsContext, points: [CGPoint], color: Color) {
        guard points.count >= 2 else { return }

        var path = Path()
        path.move(to: points[0])

        if points.count == 2 {
            path.addLine(to: points[1])
        } else {
            for i in 0..<(points.count - 1) {
                let p0 = i > 0 ? points[i - 1] : points[i]
                let p1 = points[i]
                let p2 = points[i + 1]
                let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]

                let tension: CGFloat = 6.0
                let cp1 = CGPoint(
                    x: p1.x + (p2.x - p0.x) / tension,
                    y: p1.y + (p2.y - p0.y) / tension
                )
                let cp2 = CGPoint(
                    x: p2.x - (p3.x - p1.x) / tension,
                    y: p2.y - (p3.y - p1.y) / tension
                )
                path.addCurve(to: p2, control1: cp1, control2: cp2)
            }
        }

        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }

    // Subtle gradient fill under a curve
    private func drawGradientFill(context: GraphicsContext, points: [CGPoint], size: CGSize, color: Color) {
        guard points.count >= 2 else { return }

        var fillPath = Path()
        fillPath.move(to: CGPoint(x: points[0].x, y: size.height))
        fillPath.addLine(to: points[0])

        if points.count == 2 {
            fillPath.addLine(to: points[1])
        } else {
            for i in 0..<(points.count - 1) {
                let p0 = i > 0 ? points[i - 1] : points[i]
                let p1 = points[i]
                let p2 = points[i + 1]
                let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]

                let tension: CGFloat = 6.0
                let cp1 = CGPoint(x: p1.x + (p2.x - p0.x) / tension, y: p1.y + (p2.y - p0.y) / tension)
                let cp2 = CGPoint(x: p2.x - (p3.x - p1.x) / tension, y: p2.y - (p3.y - p1.y) / tension)
                fillPath.addCurve(to: p2, control1: cp1, control2: cp2)
            }
        }

        fillPath.addLine(to: CGPoint(x: points.last!.x, y: size.height))
        fillPath.closeSubpath()

        context.fill(
            fillPath,
            with: .linearGradient(
                Gradient(colors: [color.opacity(0.12), color.opacity(0)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
    }

    // MARK: - Helpers

    private func indexForX(_ x: CGFloat, width: CGFloat) -> Int {
        guard data.count > 1 else { return 0 }
        let stepX = width / CGFloat(data.count - 1)
        return max(0, min(Int(round(x / stepX)), data.count - 1))
    }

    private func tooltip(for day: DailyTokens) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(shortDate(day.date))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle().fill(inputColor).frame(width: 5, height: 5)
                    Text(CompactNumberFormatter.format(day.inputTokens))
                        .font(.system(size: 9, design: .monospaced))
                }
                HStack(spacing: 3) {
                    Circle().fill(outputColor).frame(width: 5, height: 5)
                    Text(CompactNumberFormatter.format(day.outputTokens))
                        .font(.system(size: 9, design: .monospaced))
                }
            }
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(.ultraThinMaterial)
        )
    }

    private func shortDate(_ dateStr: String) -> String {
        Self.parseFormatter.date(from: dateStr)
            .map { Self.shortDateFormatter.string(from: $0) } ?? dateStr
    }

    private static let parseFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()
}

// MARK: - Shimmer Loading Components

/// A rectangular shimmer block for skeleton loading states
struct ShimmerBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 14
    var cornerRadius: CGFloat = 4
    @State private var phase: CGFloat = 0

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color.primary.opacity(0.06))
            .frame(width: width, height: height)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, Color.primary.opacity(0.06), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.6)
                    .offset(x: -geo.size.width * 0.3 + geo.size.width * 1.6 * phase)
                }
                .clipped()
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

struct ShimmerText: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 4) {
            // Skeleton that mimics "123K" shape
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 44, height: 12)
                .overlay(
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [
                                .clear,
                                Color.primary.opacity(0.06),
                                .clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: -geo.size.width * 0.3 + geo.size.width * 1.6 * phase)
                    }
                    .clipped()
                )

            // Skeleton that mimics "tokens" shape
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.primary.opacity(0.04))
                .frame(width: 30, height: 10)
        }
        .onAppear {
            withAnimation(
                .easeInOut(duration: 1.2)
                .repeatForever(autoreverses: false)
            ) {
                phase = 1
            }
        }
    }
}
