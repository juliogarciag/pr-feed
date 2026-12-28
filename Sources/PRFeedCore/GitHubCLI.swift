import Foundation

/// Runs the GitHub CLI. PR Feed never sees a token: `gh` keeps the sign-in
/// and makes the request.
public struct GitHubCLI: Sendable {
    /// An app opened from Finder doesn't get the shell's PATH, so the usual
    /// places are looked in by name.
    public static var usualPaths: [String] {
        let home = NSHomeDirectory()
        return ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "\(home)/.local/bin/gh",
                "\(home)/.local/share/mise/shims/gh", "\(home)/.nix-profile/bin/gh", "/run/current-system/sw/bin/gh"]
    }

    var paths: [String]
    var timeout: TimeInterval
    var environment: [String: String]

    public init(paths: [String] = GitHubCLI.usualPaths, timeout: TimeInterval = 30, environment: [String: String] = [:]) {
        self.paths = paths
        self.timeout = timeout
        self.environment = environment
    }

    public func fetch(hiddenIDs: [String]) async -> Result<GitHubSnapshot, GitHubProblem> {
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return .failure(.notInstalled)
        }
        let arguments = GitHubQuery.arguments(hiddenIDs: hiddenIDs)
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                done.resume(returning: run(path, arguments))
            }
        }
    }

    private func run(_ path: String, _ arguments: [String]) -> Result<GitHubSnapshot, GitHubProblem> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:" + (path as NSString).deletingLastPathComponent
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        env.merge(environment) { _, new in new }
        process.environment = env

        let out = Pipe(), err = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return .failure(.other("gh couldn’t be opened: \(error.localizedDescription)")) }

        let timedOut = Flag()
        let kill = DispatchWorkItem { timedOut.set(); process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)

        // Both pipes are drained at once: a full one would stop gh.
        let errors = Box()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: group) {
            errors.data = err.fileHandleForReading.readDataToEndOfFile()
        }
        let stdout = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        kill.cancel()
        if timedOut.isSet { return .failure(.offline) }
        return GitHubQuery.read(exitCode: process.terminationStatus, stdout: stdout,
                                stderr: String(decoding: errors.data, as: UTF8.self))
    }
}

/// Written on one queue and read after `group.wait()`.
private final class Box: @unchecked Sendable { var data = Data() }

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
