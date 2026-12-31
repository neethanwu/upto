import Foundation

struct DevServer: Identifiable, Equatable, Sendable {
    let pid: Int32
    let port: UInt16
    let projectName: String
    let gitBranch: String?
    let startTime: Date
    /// The agent that started it, if one did.
    let startedBy: AgentKind?
    /// Started by an agent that has since quit.
    let isLeftBehind: Bool

    var id: String { "\(pid):\(port)" }
}

/// Finds running servers and where they came from.
actor ServerScanner {
    private let queue = DispatchSerialQueue(label: "com.upto.servers", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Doesn't change while a process lives, so it is only looked up once.
    private var origins: [Int32: (start: Date, origin: ProcessOrigin?)] = [:]

    func servers() -> [DevServer] {
        let listeners = ProcessTable.listeners()
        origins = origins.filter { known in listeners.contains { $0.pid == known.key } }
        let agents = listeners.isEmpty ? [] : AgentProcess.running()

        return listeners.map { listener in
            let pid = listener.pid
            let start = ProcessTable.startTime(of: pid) ?? Date(timeIntervalSince1970: 0)
            if origins[pid]?.start != start { origins[pid] = (start, ProcessOrigin.of(pid)) }
            let origin = origins[pid]?.origin

            let folder = ProcessTable.workingDirectory(of: pid)
            let folderName = folder.map { ($0 as NSString).lastPathComponent }.flatMap { $0 == "/" ? nil : $0 }
            return DevServer(
                pid: pid, port: listener.port,
                projectName: folderName ?? ProcessTable.name(of: pid) ?? "Unknown",
                gitBranch: folder.flatMap(GitBranchReader.branch),
                startTime: start,
                startedBy: origin?.agent,
                isLeftBehind: origin?.isGone(since: start, running: agents) ?? false
            )
        }
    }
}
