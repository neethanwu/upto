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

    struct Facts {
        let parent: Int32
        let startedAt: Date
        let hasTerminal: Bool
    }

    static func facts(of pid: Int32) -> Facts? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let seconds = TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
        return Facts(
            parent: Int32(bitPattern: info.pbi_ppid),
            startedAt: Date(timeIntervalSince1970: seconds),
            hasTerminal: info.e_tdev != UInt32.max && info.e_tdev != 0
        )
    }

    static func startTime(of pid: Int32) -> Date? { facts(of: pid)?.startedAt }

    /// The process itself, its parent, the parent of that, and so on.
    static func withParents(_ pid: Int32) -> [Int32] {
        var pids = [pid]
        while pids.count < 20, let parent = parent(of: pids.last!), parent > 1 { pids.append(parent) }
        return pids
    }

    /// Terminals start shells through `login`, which belongs to root. `facts` are kept from us
    /// for such a process, but the short form isn't.
    private static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(bitPattern: info.pbsi_ppid)
    }

    /// The program a process runs.
    static func path(of pid: Int32) -> String? {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 4 * Int(MAXPATHLEN)) { buffer in
            proc_pidpath(pid, buffer.baseAddress, UInt32(buffer.count)) > 0 ? String(cString: buffer.baseAddress!) : nil
        }
    }

    struct Launch {
        var arguments: [String] = []
        var environment: [String: String] = [:]
    }

    /// The command line, and the environment variables named in `variables`. An environment can
    /// hold secrets, so the rest of it is skipped without being copied.
    static func launch(of pid: Int32, variables: Set<String> = []) -> Launch? {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        return bytes.withUnsafeBytes {
            launch(from: UnsafeRawBufferPointer(rebasing: $0.prefix(size)), variables: variables)
        }
    }

    /// The kernel's layout: the number of arguments, the program's path, some zeros, and then
    /// every argument and variable, each ending in a zero.
    static func launch(from bytes: UnsafeRawBufferPointer, variables: Set<String>) -> Launch? {
        guard bytes.count > 4 else { return nil }
        var argumentsLeft = Int(bytes.loadUnaligned(as: Int32.self))
        let afterPath = bytes.dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        var strings = afterPath.split(separator: 0, omittingEmptySubsequences: false)[...]
        var launch = Launch()
        while argumentsLeft > 0, let argument = strings.popFirst() {
            launch.arguments.append(String(decoding: argument, as: UTF8.self))
            argumentsLeft -= 1
        }
        guard !variables.isEmpty else { return launch }
        for entry in strings {
            guard let equals = entry.firstIndex(of: UInt8(ascii: "=")) else { continue }
            let name = String(decoding: entry[..<equals], as: UTF8.self)
            if variables.contains(name) {
                launch.environment[name] = String(decoding: entry[(equals + 1)...], as: UTF8.self)
            }
        }
        return launch
    }

    /// Paths of the files a process has open.
    static func openFiles(of pid: Int32) -> [String] {
        descriptors(of: pid).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return withUnsafeBytes(of: &info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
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

    static func allProcesses() -> [Int32] {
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

    private static func descriptors(of pid: Int32) -> ArraySlice<proc_fdinfo> {
        let entrySize = MemoryLayout<proc_fdinfo>.stride
        let needed = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / entrySize
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: needed + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * entrySize))
        return descriptors.prefix(Int(max(filled, 0)) / entrySize)
    }

    private static func listeningPorts(of pid: Int32) -> [UInt16] {
        descriptors(of: pid).compactMap { descriptor in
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
