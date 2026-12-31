import AppKit
import Observation
import SwiftUI

/// Everything the popover shows. Lives as long as the app; the popover does not.
@MainActor
struct Monitors {
    let services = StatusMonitor()
    let servers = ServerMonitor()
    let usage: UsageMonitor
    let agents: AgentMonitor
    let updates = UpdateChecker()

    init() {
        let usage = UsageMonitor()
        self.usage = usage
        agents = AgentMonitor(compactionSize: { await usage.claudeCompactionSize() })
    }

    /// Each monitor works at full pace only while its own tab is on screen.
    func show(_ tab: PopoverTab?) {
        services.setVisible(tab == .status)
        servers.setVisible(tab == .servers)
        usage.setVisible(tab == .usage)
        agents.setVisible(tab == .agents)
    }
}

/// The menu bar icon, and the popover while it is open.
@MainActor
final class MenuBarController {
    private let monitors: Monitors
    private let selection = PopoverSelection()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var popover: PopoverPanel?
    private var outsideClicks: Any?

    init(monitors: Monitors) {
        self.monitors = monitors
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        monitors.agents.onShow = { [weak self] in self?.close() }
        updateIcon()
        followTab()
    }

    @objc private func toggle() {
        popover == nil ? open() : close()
    }

    func open() {
        guard popover == nil, let button = item.button, let anchor = button.window?.frame else { return }
        let content = StatusPopoverView(monitors: monitors, selection: selection)
        let panel = PopoverPanel(content: content, below: anchor, on: button.window?.screen)
        panel.onClose = { [weak self] in self?.close() }
        popover = panel
        panel.makeKeyAndOrderFront(nil)
        button.highlight(true)
        monitors.show(selection.tab)

        outsideClicks = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            // A click on the icon goes to `toggle`. Closing here as well would reopen the popover.
            guard !anchor.contains(NSEvent.mouseLocation) else { return }
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        guard let panel = popover else { return }
        popover = nil
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        item.button?.highlight(false)
        monitors.show(nil)
        panel.dismiss()
        // What the views used is free now, but the allocator would hold on to it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    }

    // MARK: - Following state

    private func updateIcon() {
        withObservationTracking {
            item.button?.image = MenuBarIcon.statusImage(
                for: monitors.services.overallStatus, serverCount: monitors.servers.servers.count,
                agentNeedsYou: monitors.agents.waitingCount > 0
            )
            let waiting = monitors.agents.waitingCount > 0 ? ", an agent needs you" : ""
            item.button?.setAccessibilityLabel("upto, services \(monitors.services.overallStatus.label)\(waiting)")
        } onChange: { [weak self] in
            // Called just before the change, so read the new value a moment later.
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }

    private func followTab() {
        withObservationTracking {
            let tab = selection.tab
            if popover != nil { monitors.show(tab) }
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.followTab() }
        }
    }
}
