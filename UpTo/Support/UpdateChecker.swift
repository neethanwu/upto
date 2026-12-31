import Foundation
import Observation

/// Asks GitHub once a day whether there is a newer release, and installs it when told to.
@MainActor
@Observable
final class UpdateChecker {
    struct Release: Decodable, Equatable {
        let tag: String
        static let page = URL(string: "https://github.com/neethanwu/upto/releases/latest")!

        enum CodingKeys: String, CodingKey { case tag = "tag_name" }

        /// "0.4.0" of "v0.4.0".
        var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

        func isNewer(than installed: String) -> Bool {
            version.compare(installed, options: .numeric) == .orderedDescending
        }
    }

    /// Set if there is something newer than this copy.
    private(set) var newer: Release?
    private(set) var isInstalling = false

    /// The script from the README. Only releases have it with them, so a copy that was built
    /// from source is never replaced by one that wasn't.
    private static let installer = Bundle.main.url(forResource: "install", withExtension: "sh")
    var canInstall: Bool { Self.installer != nil }

    @ObservationIgnored private let installed: String?
    @ObservationIgnored private var poller: Poller?
    @ObservationIgnored private var lastAnswer = Date.distantPast

    private static let latest = URL(string: "https://api.github.com/repos/neethanwu/upto/releases/latest")!

    init(installed: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) {
        self.installed = installed
        guard Bundle.main.bundleURL.pathExtension == "app" else { return } // tests and `swift run`
        // Tries again after an hour if there was no network, and otherwise a day later.
        poller = Poller(visible: 3600, hidden: 3600) { [weak self] in await self?.check() }
        poller?.refresh()
    }

    private func check() async {
        guard -lastAnswer.timeIntervalSinceNow > 86_000 else { return }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: Self.latest),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return }
        lastAnswer = Date()
        learn(from: data)
    }

    /// Puts the newest release in the place of this copy and starts it, which ends this one.
    /// So it only returns if that failed, and then nothing has changed.
    func install() async {
        guard let installer = Self.installer, !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [installer.path]
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
            "UPTO_DIR": Bundle.main.bundleURL.deletingLastPathComponent().path,
        ]
        // Nothing that ends with this app, as the script goes on after that.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        await withCheckedContinuation { continuation in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume()
            }
        }
        NSLog("upto: the update failed")
    }

    func learn(from answer: Data) {
        guard let installed, let release = try? JSONDecoder().decode(Release.self, from: answer) else { return }
        newer = release.isNewer(than: installed) ? release : nil
    }
}
