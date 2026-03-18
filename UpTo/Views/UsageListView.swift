import SwiftUI

struct UsageListView: View {
    var monitor: UsageMonitor
    @Binding var selectedRange: UsageRange

    var body: some View {
        if monitor.agents.isEmpty && !monitor.isLoading {
            EmptyStateView(title: "No usage data", subtitle: "Install an AI agent to start tracking")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(monitor.agents) { agent in
                        UsageRowView(
                            usage: agent,
                            selectedRange: selectedRange,
                            isLoading: monitor.isLoading,
                            parseProgress: monitor.parseProgress
                        )
                    }
                }
            }
            .frame(maxHeight: 380)
        }
    }
}
