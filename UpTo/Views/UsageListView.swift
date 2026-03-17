import SwiftUI

struct UsageListView: View {
    var monitor: UsageMonitor

    var body: some View {
        if monitor.agents.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(monitor.agents) { agent in
                        UsageRowView(usage: agent)
                    }
                }
            }
            .frame(maxHeight: 380)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text("No usage data")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Install an AI agent to start tracking")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
