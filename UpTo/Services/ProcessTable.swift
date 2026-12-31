import Darwin
import Foundation

/// Reads the process table through libproc. The same facts used to come from running `lsof`
/// every two seconds, day and night.
enum ProcessTable {
    struct Listener: Equatable, Sendable {
        let pid: Int32
        let port: UInt16
    }

    private static let devServers: Set<String> = [
        "node", "next-server", "vite", "npm", "npx", "pnpm", "yarn",
        "python", "uvicorn", "gunicorn", "flask",
        "ruby", "puma", "rails", "thin", "unicorn",
        "java", "gradle", "mvn",
        "go", "air",
        "php", "php-fpm", "artisan",
        "deno", "bun",
        "cargo", "trunk",
        "dotnet",
        "hugo", "jekyll", "gatsby",
        "ng", "webpack", "esbuild", "turbo",
    ]
    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash"]

    /// Development servers listening on a TCP port, by port.
    static func listeners() -> [Listener] {
        var byPort: [UInt16: Listener] = [:]
        for pid in allProcesses() where name(of: pid).map(isDevServer) == true {
            for port in listeningPorts(of: pid) where byPort[port] == nil {
                byPort[port] = Listener(pid: pid, port: port)
            }
        }
        return byPort.values.sorted { $0.port < $1.port }
    }

    static func isDevServer(_ name: String) -> Bool { devServers.contains(baseName(name)) }

    /// "Python" and "python3.12" are both "python"; "next-server (v15)" is "next-server".
    static func baseName(_ name: String) -> String {
        let word = name.lowercased().prefix { $0 != " " }
        let end = word.lastIndex { !$0.isNumber && $0 != "." }
        return end.map { String(word[...$0]) } ?? String(word)
    }

    static func name(of pid: Int32) -> String? {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 256) { buffer in
            proc_name(pid, buffer.baseAddress, 256) > 0 ? String(cString: buffer.baseAddress!) : nil
        }
    }

    static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return path.isEmpty ? nil : path
    }

    static func startTime(of pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    /// Stops a server along with the wrappers around it (`npm run dev` is npm, sh, and node).
    /// A server started by a coding agent can share a process group with the agent itself, so
    /// the group is only signalled when it holds nothing but dev tools and shells.
    static func terminate(_ pid: Int32, startedAt: Date) {
        guard startTime(of: pid) == startedAt else { return } // the pid now belongs to something else
        let group = getpgid(pid)
        if group > 1, group != getpgrp(), canTerminateGroup(of: processes(inGroup: group).map { name(of: $0) }) {
            kill(-group, SIGTERM)
        } else {
            kill(pid, SIGTERM)
        }
    }

    static func canTerminateGroup(of names: [String?]) -> Bool {
        !names.isEmpty && names.allSatisfy { name in
            name.map { isDevServer($0) || shells.contains(baseName($0)) } ?? false
        }
    }

    // MARK: - libproc

    private static func allProcesses() -> [Int32] {
        list { proc_listallpids($0, $1) }
    }

    private static func processes(inGroup group: Int32) -> [Int32] {
        list { proc_listpgrppids(group, $0, $1) }
    }

    private static func list(_ call: (UnsafeMutableRawPointer?, Int32) -> Int32) -> [Int32] {
        let capacity = Int(call(nil, 0)) + 64 // processes may start between the two calls
        var pids = [Int32](repeating: 0, count: capacity)
        let count = call(&pids, Int32(capacity * MemoryLayout<Int32>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }
    }

    private static func listeningPorts(of pid: Int32) -> [UInt16] {
        let entrySize = MemoryLayout<proc_fdinfo>.stride
        let needed = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / entrySize
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: needed + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * entrySize))

        return descriptors.prefix(Int(max(filled, 0)) / entrySize).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return nil }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP),
                  info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
            else { return nil }
            let port = info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport
            return UInt16(bigEndian: UInt16(truncatingIfNeeded: port))
        }
    }
}
