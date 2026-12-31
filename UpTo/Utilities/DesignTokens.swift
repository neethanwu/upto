import SwiftUI

// MARK: - Colors

extension Color {
    /// Blue accent — menu bar icon active triangle, tab badge, chart input
    static func accentBlue(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x0A/255, green: 0x84/255, blue: 0xFF/255)
            : Color(red: 0x00/255, green: 0x6E/255, blue: 0xE6/255)
    }

    /// Green status — operational indicator, chart output
    static func statusGreen(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x30/255, green: 0xD1/255, blue: 0x58/255)
            : Color(red: 0x2D/255, green: 0xB8/255, blue: 0x4D/255)
    }

    /// Orange status — degraded service
    static let statusOrange = Color(red: 0xFF/255, green: 0x9F/255, blue: 0x0A/255)

    /// Orange for text: darker in light mode, where the status colour is hard to read
    static func attention(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? statusOrange : Color(red: 0xB2/255, green: 0x5E/255, blue: 0x00/255)
    }

    /// Red destructive — kill/delete actions
    static func destructiveRed(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1, green: 0x45/255, blue: 0x3A/255)
            : Color(red: 1, green: 0x3B/255, blue: 0x30/255)
    }

    /// Hover background
    static func hoverBackground(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.06 : 0.05)
    }
}

// MARK: - Type

/// Every text in the popover uses one of these. Nothing is smaller than 11 points.
extension Font {
    static let brand = Font.system(size: 15, weight: .bold)
    static func tab(isActive: Bool) -> Font { .system(size: 13, weight: isActive ? .semibold : .regular) }
    /// The name of a project, agent or service: what a row is about.
    static let rowTitle = Font.system(size: 14, weight: .semibold)
    /// What there is to say about it.
    static let rowDetail = Font.system(size: 12)
    static let action = Font.system(size: 12, weight: .medium)
    /// Captions and labels inside something already open.
    static let small = Font.system(size: 11)

    /// Monospaced text is always data.
    static let port = Font.system(size: 16, weight: .semibold, design: .monospaced)
    static let figure = Font.system(size: 16, weight: .medium, design: .monospaced)
    static let total = Font.system(size: 14, weight: .medium, design: .monospaced)
    static let data = Font.system(size: 12, design: .monospaced)
    static let smallData = Font.system(size: 11, design: .monospaced)
}

// MARK: - Spacing

enum Spacing {
    static let popoverWidth: CGFloat = 340
    static let contentMaxHeight: CGFloat = 420
    /// From the popover's edge to its content, on every tab.
    static let rowH: CGFloat = 16
    static let rowV: CGFloat = 9
    /// Between a row's logo and its text.
    static let gap: CGFloat = 12
    static let logo: CGFloat = 22
    static let emptyStateV: CGFloat = 28
}

// MARK: - Corner Radius

enum Radius {
    static let row: CGFloat = 8
    static let action: CGFloat = 6
    static let input: CGFloat = 6
}

// MARK: - Animation

enum Timing {
    static let hover: Animation = .easeOut(duration: 0.15)
    /// For everything that changes the popover's height, always through `Reveal` or `Switcher`.
    /// Animated any other way, the window jumps to its new height while its content still moves.
    @MainActor static var resize: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.3)
    }
    static let stateChange: Animation = .easeOut(duration: 0.2)
    static let refreshSpin: Animation = .linear(duration: 0.5)
}

// MARK: - Reusable Components

/// The rows of a tab. Scrolls when there are too many, and only then has a line at the bottom,
/// where rows disappear under it.
struct RowList<Rows: View>: View {
    @ViewBuilder let rows: Rows
    @State private var overflows = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) { rows }
                .onGeometryChange(for: Bool.self) { $0.size.height > Spacing.contentMaxHeight } action: { overflows = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Spacing.contentMaxHeight)
        .overlay(alignment: .bottom) {
            if overflows { Rectangle().fill(.primary.opacity(0.1)).frame(height: 1) }
        }
    }
}

extension View {
    /// A row's highlight while the pointer is over it, rounded and clear of the popover's edges.
    func rowHighlight(_ isHovering: Bool) -> some View { modifier(RowHighlight(isHovering: isHovering)) }
}

private struct RowHighlight: ViewModifier {
    let isHovering: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(isHovering ? Color.hoverBackground(colorScheme) : .clear)
                    .padding(.horizontal, 6)
            }
            .animation(Timing.hover, value: isHovering)
    }
}

/// Points right, or down once `isOpen`.
struct Chevron: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .frame(width: 10)
    }
}

/// A thin bar showing how much of something is used. Grey until there is reason to look.
struct Meter: View {
    let value: Double
    var isAlarming = false

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.14))
            Capsule()
                .fill(isAlarming ? AnyShapeStyle(Color.statusOrange) : AnyShapeStyle(.secondary))
                .frame(width: max(geometry.size.width * min(max(value, 0), 1), geometry.size.height))
        }
        .accessibilityHidden(true)
    }
}

struct EmptyStateView: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.rowTitle)
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.rowDetail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.rowH)
        .padding(.vertical, Spacing.emptyStateV)
    }
}
