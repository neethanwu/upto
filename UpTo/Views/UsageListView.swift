import SwiftUI

struct UsageListView: View {
    var monitor: UsageMonitor
    let range: UsageRange

    var body: some View {
        VStack(spacing: 0) {
            if let progress = monitor.progress { IndexingBar(progress: progress) }

            if monitor.agents.isEmpty {
                EmptyStateView(
                    title: "No usage yet",
                    subtitle: "Claude Code, Codex, Antigravity, and Grok Build appear here once used"
                )
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(monitor.agents) { UsageRowView(usage: $0, range: range) }
                    }
                }
                .frame(maxHeight: Spacing.contentMaxHeight)
            }
        }
        .animation(Timing.stateChange, value: monitor.progress == nil)
    }
}

/// Shown while older sessions are still being read, so partial totals aren't taken as final.
private struct IndexingBar: View {
    let progress: Double

    var body: some View {
        HStack(spacing: 8) {
            Text("Reading history")
            ProgressView(value: min(max(progress, 0), 1))
                .progressViewStyle(.linear)
                .controlSize(.small)
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.rowH)
        .padding(.top, Spacing.rowV)
    }
}
