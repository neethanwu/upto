import Foundation

struct DevServer: Identifiable, Equatable, Sendable {
    let pid: Int32
    let port: UInt16
    let projectName: String
    let gitBranch: String?
    let startTime: Date

    var id: String { "\(pid):\(port)" }

    init(_ listener: ProcessTable.Listener) {
        pid = listener.pid
        port = listener.port
        let folder = ProcessTable.workingDirectory(of: pid)
        let folderName = folder.map { ($0 as NSString).lastPathComponent }.flatMap { $0 == "/" ? nil : $0 }
        projectName = folderName ?? ProcessTable.name(of: pid) ?? "Unknown"
        gitBranch = folder.flatMap(GitBranchReader.branch)
        startTime = ProcessTable.startTime(of: pid) ?? Date(timeIntervalSince1970: 0)
    }
}
