import AppKit
import Observation
import PRFeedCore
import ServiceManagement

/// Everything the menu, Settings and the feed show.
@MainActor @Observable
final class FeedModel {
    static let checkEvery: Duration = .seconds(60)

    private(set) var preferences: Preferences
    /// The last good answer. Kept when a later check fails, so a sign-in
    /// problem never looks like having no pull requests.
    private(set) var snapshot: GitHubSnapshot?
    private(set) var problem: GitHubProblem?
    private(set) var lastSuccess: Date?
    private(set) var isChecking = false
    private(set) var serverProblem: FeedServer.Problem?
    private(set) var port: UInt16
    private(set) var opensAtLogin = false
    private(set) var loginNote: String?

    @ObservationIgnored private let secret: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cli: GitHubCLI
    @ObservationIgnored private var server: FeedServer?

    init(defaults: UserDefaults = .standard, cli: GitHubCLI = GitHubCLI()) {
        self.defaults = defaults
        self.cli = cli
        preferences = defaults.data(forKey: "preferences")
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        let savedPort = UInt16(clamping: defaults.integer(forKey: "port"))
        port = savedPort > 0 ? savedPort : 47813
        // Other programs on this Mac can reach the feed, so its address has
        // to be known to be read.
        secret = defaults.string(forKey: "secret") ?? {
            let made = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            defaults.set(made, forKey: "secret")
            return made
        }()
        readLoginItem()
        startServer()
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: Self.checkEvery, tolerance: .seconds(5))
            }
        }
    }

    // MARK: - the list

    var all: [PullRequest] { snapshot?.pullRequests ?? [] }
    var matching: [PullRequest] { preferences.matching(all) }
    var served: [PullRequest] { preferences.served(all) }
    /// Repositories to offer in Settings: those seen, and those left out.
    var repos: [String] {
        Set(all.map(\.repo)).union(preferences.excludedRepos).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func isServed(_ pr: PullRequest) -> Bool { !preferences.hiddenIDs.contains(pr.id) }

    func setServed(_ served: Bool, _ pr: PullRequest) {
        change {
            $0.hiddenIDs.removeAll { $0 == pr.id }
            if !served { $0.hiddenIDs.append(pr.id) }
        }
    }

    func change(_ edit: (inout Preferences) -> Void) {
        let wasOn = preferences.isOn
        edit(&preferences)
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "preferences") }
        if preferences.isOn, !wasOn { checkNow() }
    }

    // MARK: - GitHub

    func checkNow() { Task { await check() } }

    /// Nothing is asked of GitHub while the feed is off.
    private func check() async {
        guard preferences.isOn, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        switch await cli.fetch(hiddenIDs: preferences.hiddenIDs) {
        case .success(let fresh):
            snapshot = fresh
            problem = nil
            lastSuccess = .now
            if !fresh.closedIDs.isEmpty { change { $0.hiddenIDs.removeAll(where: fresh.closedIDs.contains) } }
        case .failure(let failure):
            problem = failure
        }
    }

    // MARK: - the feed

    private var path: String { "/\(secret)/prs.xml" }
    var address: String { "http://127.0.0.1:\(port)\(path)" }

    func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
    }

    private func response() -> FeedResponse {
        // Off is an empty feed rather than no feed: a reader that can't
        // reach one keeps its old posts.
        guard preferences.isOn else { return FeedResponse(status: 200, body: AtomFeed.xml([], updated: .now)) }
        // And before the first answer it's no feed, so the old posts stay.
        guard snapshot != nil else { return FeedResponse(status: 503, body: "") }
        return FeedResponse(status: 200, body: AtomFeed.xml(served, updated: lastSuccess ?? .now))
    }

    /// Tries until the port is free: the program that has it may quit.
    private func startServer() {
        server = nil
        do throws(FeedServer.Problem) {
            server = try FeedServer(port: port, path: path) { [weak self] in
                await self?.response() ?? FeedResponse(status: 503, body: "")
            }
            serverProblem = nil
        } catch {
            serverProblem = error
            let tried = port
            Task {
                try? await Task.sleep(for: .seconds(5))
                if server == nil, port == tried { startServer() }
            }
        }
    }

    /// Another program has the port for good. The address changes with it.
    func useAnotherPort() {
        port = UInt16.random(in: 49152...65000)
        defaults.set(Int(port), forKey: "port")
        startServer()
    }

    // MARK: - start at login

    func readLoginItem() {
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled || status == .requiresApproval
        loginNote = status == .requiresApproval ? "Allow PR Feed in System Settings › General › Login Items." : nil
    }

    func setOpensAtLogin(_ on: Bool) {
        var failure: String?
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            failure = error.localizedDescription
        }
        readLoginItem()
        if let failure, loginNote == nil { loginNote = failure }
    }
}
