import Foundation

/// Lets at most one refresh run at a time without losing a request that arrives meanwhile.
/// Modelled in `formal/RefreshGate.tla`.
struct RefreshGate {
    private(set) var isRunning = false
    private var isRequestedAgain = false

    /// Returns true if the caller must start a run now.
    mutating func request() -> Bool {
        if isRunning {
            isRequestedAgain = true
            return false
        }
        isRunning = true
        return true
    }

    /// Call when a run ends. Returns true if the caller must run again.
    mutating func finish() -> Bool {
        isRunning = isRequestedAgain
        isRequestedAgain = false
        return isRunning
    }
}

/// Repeats some work: often while the popover is open, rarely while it is closed.
@MainActor
final class Poller {
    private let visibleInterval: TimeInterval
    private let hiddenInterval: TimeInterval
    private let work: @MainActor () async -> Void
    private var gate = RefreshGate()
    private var timer: Timer?

    init(visible: TimeInterval, hidden: TimeInterval, work: @escaping @MainActor () async -> Void) {
        visibleInterval = visible
        hiddenInterval = hidden
        self.work = work
        schedule()
    }

    var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            schedule()
            if isVisible { refresh() }
        }
    }

    func refresh() {
        guard gate.request() else { return }
        Task {
            repeat { await work() } while gate.finish()
        }
    }

    private func schedule() {
        timer?.invalidate()
        let interval = isVisible ? visibleInterval : hiddenInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = interval / 5 // lets macOS group wake-ups
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
