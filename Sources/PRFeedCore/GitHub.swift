import Foundation

/// Why the last check failed.
public enum GitHubProblem: Error, Equatable, Sendable {
    case notInstalled
    case signedOut
    case signInExpired
    case offline
    case rateLimited
    case other(String)
}

/// A successful check.
public struct GitHubSnapshot: Equatable, Sendable {
    public var login: String
    public var pullRequests: [PullRequest]
    /// Hidden pull requests that have since been closed or merged.
    public var closedIDs: Set<String>
    /// GitHub left out an organization that needs a single sign-on.
    public var needsSSO: Bool
}

/// The question put to `gh`, and how its answer is read. Pure, so the tests
/// can hold it; `GitHubCLI` runs the process.
public enum GitHubQuery {
    static let perGroup = 50
    /// GitHub looks up at most 100 ids at a time.
    static let maxHidden = 100

    static func search(_ group: PullRequestGroup) -> String {
        let who = switch group {
        case .review: "review-requested:@me"
        case .mine: "author:@me"
        case .assigned: "assignee:@me"
        }
        return "is:pr is:open archived:false sort:updated-desc \(who)"
    }

    /// `hiddenIDs` are asked about too, so one can be forgotten once closed.
    public static func arguments(hiddenIDs: [String]) -> [String] {
        let searches = PullRequestGroup.allCases.map {
            "\($0.rawValue): search(query: \"\(search($0))\", type: ISSUE, first: \(perGroup)) { nodes { ...pr } }"
        }.joined(separator: " ")
        // Ids come from GitHub, but nothing except id characters goes in the query.
        let ids = hiddenIDs.suffix(maxHidden)
            .filter { $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-=+/".contains($0)) } }
            .map { "\"\($0)\"" }.joined(separator: ",")
        let hidden = ids.isEmpty ? "" : "hidden: nodes(ids: [\(ids)]) { ... on PullRequest { id state } }"
        let query = """
        query { viewer { login } \(searches) \(hidden) } \
        fragment pr on PullRequest { id number title url isDraft updatedAt repository { nameWithOwner } }
        """
        return ["api", "graphql", "--hostname", "github.com", "--include", "-f", "query=\(query)"]
    }

    public static func read(exitCode: Int32, stdout: Data, stderr: String) -> Result<GitHubSnapshot, GitHubProblem> {
        // Some errors still come with a full answer (a hidden pull request
        // whose repository is gone), so the answer is tried first.
        let (headers, body) = split(stdout)
        let answer = try? decoder.decode(Answer.self, from: body)
        if let data = answer?.data, let snapshot = snapshot(data, errors: answer?.errors ?? [], headers: headers) {
            return .success(snapshot)
        }
        return .failure(problem(exitCode: exitCode, errors: answer?.errors ?? [], headers: headers, stderr: stderr))
    }

    private static func snapshot(_ data: Answer.Payload, errors: [Answer.Problem], headers: String) -> GitHubSnapshot? {
        guard let login = data.viewer?.login,
              let review = data.review?.nodes, let mine = data.mine?.nodes, let assigned = data.assigned?.nodes
        else { return nil }
        var seen = Set<String>()
        var all: [PullRequest] = []
        for (group, nodes) in [(PullRequestGroup.review, review), (.mine, mine), (.assigned, assigned)] {
            let found = nodes.compactMap { $0?.pullRequest(in: group) }.sorted { $0.updatedAt > $1.updatedAt }
            all += found.filter { seen.insert($0.id).inserted }
        }
        let closed = (data.hidden ?? []).compactMap { $0 }.filter { $0.state != nil && $0.state != "OPEN" }
        let sso = headers.lowercased().contains("x-github-sso:")
            || errors.contains { $0.message.localizedCaseInsensitiveContains("SAML") }
        return GitHubSnapshot(login: login, pullRequests: all, closedIDs: Set(closed.compactMap(\.id)), needsSSO: sso)
    }

    private static func problem(exitCode: Int32, errors: [Answer.Problem], headers: String, stderr: String) -> GitHubProblem {
        let said = stderr.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { said.contains($0) } }
        if errors.contains(where: { $0.type == "RATE_LIMITED" }) || has("rate limit", "http 429") { return .rateLimited }
        if has("http 401", "bad credentials") { return .signInExpired }
        // gh's own exit code for "needs a sign-in".
        if exitCode == 4 || has("gh auth login") { return .signedOut }
        if has("error connecting to", "dial tcp", "no such host", "network is unreachable", "timeout", "timed out",
               "connection refused", "connection reset", "proxyconnect") { return .offline }
        let line = errors.first?.message ?? stderr.split(whereSeparator: \.isNewline).first.map(String.init)
        return .other(line.map { String($0.prefix(200)) } ?? "gh stopped with code \(exitCode).")
    }

    /// `--include` puts the response's headers before its JSON.
    private static func split(_ data: Data) -> (headers: String, body: Data) {
        for separator in ["\r\n\r\n", "\n\n"] {
            if data.starts(with: Data("HTTP/".utf8)), let range = data.range(of: Data(separator.utf8)) {
                return (String(decoding: data[..<range.lowerBound], as: UTF8.self), Data(data[range.upperBound...]))
            }
        }
        return ("", data)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

private struct Answer: Decodable {
    struct Payload: Decodable {
        var viewer: Viewer?
        var review, mine, assigned: Search?
        var hidden: [Hidden?]?
    }
    struct Viewer: Decodable { var login: String }
    struct Search: Decodable { var nodes: [Node?]? }
    struct Hidden: Decodable { var id: String?; var state: String? }
    struct Repository: Decodable { var nameWithOwner: String }
    struct Problem: Decodable { var type: String?; var message: String }
    struct Node: Decodable {
        var id: String?
        var number: Int?
        var title: String?
        var url: URL?
        var isDraft: Bool?
        var updatedAt: Date?
        var repository: Repository?

        func pullRequest(in group: PullRequestGroup) -> PullRequest? {
            guard let id, let number, let title, let url, let updatedAt, let repository else { return nil }
            return PullRequest(id: id, number: number, title: title, url: url, repo: repository.nameWithOwner,
                               isDraft: isDraft ?? false, updatedAt: updatedAt, group: group)
        }
    }
    var data: Payload?
    var errors: [Problem]?
}
