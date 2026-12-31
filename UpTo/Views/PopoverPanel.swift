import AppKit
import SwiftUI

/// The window under the menu bar icon. Built when it opens and thrown away when it closes.
///
/// The window itself never changes its size. It is as tall as the popover can get and empty
/// where there is no content, so the popover can grow and shrink without the window system,
/// which would show the new size and the new content in different frames.
@MainActor
final class PopoverPanel: NSPanel {
    var onClose: () -> Void = {}
    /// How much of the window the popover takes up, from the top.
    private(set) var popoverHeight: CGFloat = 0

    private static let gap: CGFloat = 5
    /// Around the popover, for its shadow. Above it there is only the gap to the menu bar.
    private static let margin: CGFloat = 36
    private static let tallest: CGFloat = Spacing.contentMaxHeight + 200

    init(content: some View, below anchor: NSRect, on screen: NSScreen?) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]

        let host = NSHostingView(rootView: content
            .clipShape(PopoverBackground.shape)
            .background(PopoverBackground())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] in self?.popoverHeight = $0 }
            .padding([.horizontal, .bottom], Self.margin)
            .padding(.top, Self.gap)
            .frame(maxHeight: .infinity, alignment: .top)
        )
        host.sizingOptions = []
        contentView = host

        let width = Spacing.popoverWidth
        var left = anchor.midX - width / 2
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            left = min(max(left, area.minX + Self.gap), area.maxX - width - Self.gap)
        }
        let height = Self.gap + Self.tallest + Self.margin
        setFrame(NSRect(
            x: left - Self.margin, y: anchor.minY - height, width: width + 2 * Self.margin, height: height
        ), display: false)
        host.layoutSubtreeIfNeeded()
    }

    /// Text fields need a key window, which a borderless one isn't by default.
    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { onClose() }

    /// Most clicks beside the popover go to what is behind the window. Some hit the shadow.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !popoverFrame.contains(event.locationInWindow) { return onClose() }
        super.sendEvent(event)
    }

    /// In the window's coordinates.
    var popoverFrame: NSRect {
        NSRect(
            x: Self.margin, y: frame.height - Self.gap - popoverHeight, width: Spacing.popoverWidth, height: popoverHeight
        )
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                self.orderOut(nil)
                self.contentView = nil
            }
        }
    }
}

/// What the system's own menu bar windows look like: glass, or the older material before
/// macOS 26, with a thin edge and a shadow.
private struct PopoverBackground: NSViewRepresentable {
    static let radius: CGFloat = 18
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

    func makeNSView(context: Context) -> BackgroundView { BackgroundView() }
    func updateNSView(_ view: BackgroundView, context: Context) {}

    final class BackgroundView: NSView {
        private let shade = CALayer()
        private let aroundThePopover = CAShapeLayer()
        private let edge = CALayer()
        private let surface: NSView

        init() {
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView()
                glass.cornerRadius = radius
                surface = glass
            } else {
                let material = NSVisualEffectView()
                material.material = .popover
                material.blendingMode = .behindWindow
                material.state = .active
                material.maskImage = Self.mask
                surface = material
            }
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(shade)
            addSubview(surface)
            shade.shadowRadius = 12
            shade.shadowOffset = CGSize(width: 0, height: -6)
            // Only outside: the glass would show a shadow beneath it.
            aroundThePopover.fillRule = .evenOdd
            shade.mask = aroundThePopover
            edge.cornerRadius = radius
            edge.cornerCurve = .continuous
            edge.borderWidth = 0.5
            edge.zPosition = 1
            layer?.addSublayer(edge)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.frame = bounds
            shade.frame = bounds
            aroundThePopover.frame = bounds
            edge.frame = bounds
            // Starts a little lower, so nothing of it is left where the window ends, at the menu bar.
            let (_, lower) = bounds.divided(atDistance: shade.shadowRadius, from: .maxYEdge)
            shade.shadowPath = PopoverBackground.shape.path(in: lower).cgPath
            let outside = CGMutablePath()
            outside.addRect(bounds.insetBy(dx: -60, dy: -60))
            outside.addPath(PopoverBackground.shape.path(in: bounds).cgPath)
            aroundThePopover.path = outside
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            shade.shadowOpacity = isDark ? 0.5 : 0.25
            edge.borderColor = isDark ? CGColor(gray: 1, alpha: 0.2) : CGColor(gray: 0, alpha: 0.15)
        }

        /// Stretches in the middle and keeps its corners.
        private static let mask: NSImage = {
            let side = radius * 2 + 1
            let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(cgPath: PopoverBackground.shape.path(in: rect).cgPath).fill()
                return true
            }
            image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            image.resizingMode = .stretch
            return image
        }()
    }
}
