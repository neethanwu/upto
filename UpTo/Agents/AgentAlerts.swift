import Foundation

/// Decides when a waiting agent is worth an alert: once per wait, and only if the wait lasts,
/// since a question answered right away needs no reminder.
struct AgentAlerts {
    static let patience: TimeInterval = 10

    /// When each waiting session was first seen waiting, and whether that has been dealt with.
    private var waits: [String: (began: Date, isSettled: Bool)] = [:]
    private var isFirstLook = true

    /// Sessions to alert about now, and sessions whose alert is out of date.
    mutating func update(_ sessions: [AgentSession], now: Date = Date()) -> (due: [AgentSession], over: [String]) {
        let waiting = sessions.filter { $0.state == .needsYou }
        let ids = Set(waiting.map(\.id))
        let over = waits.keys.filter { !ids.contains($0) }
        for id in over { waits[id] = nil }

        var due: [AgentSession] = []
        for session in waiting {
            let began = session.since ?? waits[session.id]?.began ?? now
            var wait = waits[session.id] ?? (began, isFirstLook) // what was waiting before launch is old news
            if began > wait.began { wait = (began, false) }
            if !wait.isSettled, now.timeIntervalSince(wait.began) >= Self.patience {
                wait.isSettled = true
                due.append(session)
            }
            waits[session.id] = wait
        }
        isFirstLook = false
        return (due, over)
    }
}
