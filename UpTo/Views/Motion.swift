import SwiftUI

/// What opens under a row. Its height is part of the layout in every frame, so the rows below
/// and the window move together with it. Change `isOpen` with `Timing.resize`.
struct Reveal<Content: View>: View {
    let isOpen: Bool
    @ViewBuilder let content: () -> Content
    /// Stays in place once opened, as it has to be there while it closes.
    @State private var wasOpened = false

    var body: some View {
        RevealLayout(share: isOpen ? 1 : 0) {
            if isOpen || wasOpened {
                VStack(spacing: 0) { content() }.opacity(isOpen ? 1 : 0)
            }
        }
        .clipped()
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
        .onChange(of: isOpen, initial: true) { if isOpen { wasOpened = true } }
    }
}

private struct RevealLayout: Layout {
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return CGSize(width: proposal.width ?? 0, height: 0) }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * min(max(share, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Fades from one content to another while its height moves from the old one's to the new one's.
struct Switcher<ID: Hashable, Content: View>: View {
    @Binding var selection: ID
    @ViewBuilder let content: (ID) -> Content

    /// What is on screen. Follows `selection` once the current height is held.
    @State private var shown: ID
    @State private var height: CGFloat = 0
    /// Animations under way. Until they are done `height` counts, and after that the content's.
    @State private var changes = 0

    init(selection: Binding<ID>, @ViewBuilder content: @escaping (ID) -> Content) {
        _selection = selection
        _shown = State(initialValue: selection.wrappedValue)
        self.content = content
    }

    var body: some View {
        SwitcherLayout(height: height, isHeld: changes > 0) {
            ZStack(alignment: .top) {
                content(shown)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [shown] in measured($0, of: shown) }
                    .id(shown)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.08)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))
                    ))
            }
        }
        .clipped()
        .onChange(of: selection) { animate { shown = selection } }
    }

    private func measured(_ natural: CGFloat, of id: ID) {
        guard id == shown, natural != height else { return }
        if changes > 0 { animate { height = natural } } else { height = natural }
    }

    private func animate(_ change: () -> Void) {
        changes += 1
        withAnimation(Timing.resize, completionCriteria: .removed, change) { changes -= 1 }
    }
}

private struct SwitcherLayout: Layout {
    var height: CGFloat
    let isHeld: Bool

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: isHeld ? max(height, 0) : size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
