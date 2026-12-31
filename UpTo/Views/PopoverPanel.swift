import AppKit
import SwiftUI

/// The window under the menu bar icon. Built when it opens and thrown away when it closes.
/// As tall as its content, growing downwards from the menu bar.
@MainActor
final class PopoverPanel: NSPanel {
    var onClose: () -> Void = {}

    private static let gap: CGFloat = 5
    private static let radius: CGFloat = 12

    init(content: some View, below anchor: NSRect, on screen: NSScreen?) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.radius
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true

        let host = NSHostingView(rootView: content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] in self?.fit(height: $0) }
            .frame(maxHeight: .infinity, alignment: .top)
            // The material alone lets too much of the desktop through to read small text on.
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.82))
        )
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)
        contentView = background

        let width = Spacing.popoverWidth
        var left = anchor.midX - width / 2
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            left = min(max(left, area.minX + Self.gap), area.maxX - width - Self.gap)
        }
        let height = host.fittingHeight
        setFrame(NSRect(x: left, y: anchor.minY - Self.gap - height, width: width, height: height), display: false)
    }

    /// Text fields need a key window, which a borderless one isn't by default.
    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { onClose() }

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

    private func fit(height: CGFloat) {
        guard height > 0, abs(height - frame.height) >= 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
        invalidateShadow()
    }
}

private extension NSHostingView {
    /// How tall the content wants to be at the popover's width.
    var fittingHeight: CGFloat {
        sizingOptions = .intrinsicContentSize
        defer { sizingOptions = [] }
        return fittingSize.height
    }
}
