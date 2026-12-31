import AppKit
import SwiftUI

/// A dot that breathes slowly. Core Animation runs the pulse in the window server, so it costs
/// this process nothing. A repeating SwiftUI animation redraws on the main thread every frame,
/// even while the popover is closed.
struct StatusDot: NSViewRepresentable {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size: CGFloat = 6

    func makeNSView(context: Context) -> DotView { DotView() }

    func updateNSView(_ view: DotView, context: Context) {
        view.color = NSColor(color)
        view.pulses = !reduceMotion
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DotView, context: Context) -> CGSize? {
        CGSize(width: Self.size, height: Self.size)
    }

    final class DotView: NSView {
        var color = NSColor.systemGray { didSet { needsDisplay = true } }
        var pulses = true { didSet { updatePulse() } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            layer?.backgroundColor = color.cgColor
            layer?.cornerRadius = StatusDot.size / 2
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updatePulse()
        }

        private func updatePulse() {
            guard pulses, window != nil else {
                layer?.removeAnimation(forKey: "pulse")
                return
            }
            guard layer?.animation(forKey: "pulse") == nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.45
            pulse.duration = 1.4
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(pulse, forKey: "pulse")
        }
    }
}
