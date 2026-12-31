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

// MARK: - Spacing

enum Spacing {
    static let rowH: CGFloat = 14
    static let rowV: CGFloat = 10
    static let headerV: CGFloat = 12
    static let emptyStateV: CGFloat = 24
    static let contentMaxHeight: CGFloat = 380
    static let popoverWidth: CGFloat = 320
}

// MARK: - Corner Radius

enum Radius {
    static let action: CGFloat = 5
    static let input: CGFloat = 6
}

// MARK: - Animation

enum Timing {
    static let hover: Animation = .easeOut(duration: 0.15)
    static let stateChange: Animation = .easeOut(duration: 0.2)
    static let refreshSpin: Animation = .linear(duration: 0.5)
}

// MARK: - Reusable Components

struct EmptyStateView: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.rowH)
        .padding(.vertical, Spacing.emptyStateV)
    }
}
