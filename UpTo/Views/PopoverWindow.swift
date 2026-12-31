import AppKit
import SwiftUI

/// The popover's own background. The system material behind a menu bar window lets different
/// amounts of the desktop through as the window grows, which made expanded rows hard to read.
/// This one is the same for every tab at every height.
struct PopoverBackground: View {
    let onVisibilityChange: (Bool) -> Void

    var body: some View {
        ZStack {
            BlurView(onVisibilityChange: onVisibilityChange)
            Color(nsColor: .windowBackgroundColor).opacity(0.82)
        }
        .ignoresSafeArea()
    }
}

/// Blurs what is behind the window, and does two things SwiftUI leaves out for menu bar windows:
/// - It reports when the window is on screen. A closed window stays alive without its views being
///   told, so work has to be stopped by hand.
/// - It keeps the window as tall as its content. The window otherwise stays at the height it was
///   opened with, and cuts off the header once a row is expanded.
private struct BlurView: NSViewRepresentable {
    let onVisibilityChange: (Bool) -> Void

    func makeNSView(context: Context) -> WindowWatchingView {
        let view = WindowWatchingView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.onVisibilityChange = onVisibilityChange
        return view
    }

    func updateNSView(_ view: WindowWatchingView, context: Context) {
        view.onVisibilityChange = onVisibilityChange
    }

    final class WindowWatchingView: NSVisualEffectView {
        var onVisibilityChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?
        private var wasVisible = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = window.map { window in
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            report()
            fitWindow()
        }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            // Not during layout: resizing the window starts another one.
            DispatchQueue.main.async { [weak self] in self?.fitWindow() }
        }

        private func fitWindow() {
            guard let window, bounds.height > 0, abs(window.frame.height - bounds.height) >= 1 else { return }
            var frame = window.frame
            frame.origin.y = frame.maxY - bounds.height
            frame.size.height = bounds.height
            window.setFrame(frame, display: true)
        }

        private func report() {
            let isVisible = window?.occlusionState.contains(.visible) ?? false
            guard isVisible != wasVisible else { return }
            wasVisible = isVisible
            // SwiftUI may be in the middle of an update when the window appears.
            DispatchQueue.main.async { [weak self] in self?.onVisibilityChange?(isVisible) }
        }
    }
}
