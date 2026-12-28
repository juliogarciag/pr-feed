import Foundation
import Testing
@testable import PRFeedCore

private func pr(_ id: String, _ group: PullRequestGroup = .mine, title: String = "Title", repo: String = "me/app",
                draft: Bool = false) -> PullRequest {
    PullRequest(id: id, number: 1, title: title, url: URL(string: "https://github.com/\(repo)/pull/1?a=1&b=2")!,
                repo: repo, isDraft: draft, updatedAt: Date(timeIntervalSince1970: 0), group: group)
}

private func node(_ id: String, updated: String = "2026-12-01T00:00:00Z") -> String {
    #"{"id":"\#(id)","number":7,"title":"T \#(id)","url":"https://github.com/o/r/pull/7","isDraft":false,"updatedAt":"\#(updated)","repository":{"nameWithOwner":"o/r"}}"#
}

private func read(_ json: String, headers: String = "HTTP/2.0 200 OK\r\nX: y", code: Int32 = 0, stderr: String = "")
    -> Result<GitHubSnapshot, GitHubProblem> {
    GitHubQuery.read(exitCode: code, stdout: Data("\(headers)\r\n\r\n\(json)".utf8), stderr: stderr)
}

private func failure(_ code: Int32, _ stderr: String, stdout: String = "") -> GitHubProblem? {
    guard case .failure(let problem) = GitHubQuery.read(exitCode: code, stdout: Data(stdout.utf8), stderr: stderr)
    else { return nil }
    return problem
}

@Suite struct Choosing {
    @Test func everythingIsServedAtFirst() {
        let all = [pr("a", .review), pr("b", .mine, draft: true), pr("c", .assigned)]
        #expect(Preferences().served(all) == all)
    }

    @Test func settingsAndUncheckedOnesAreLeftOut() {
        var preferences = Preferences()
        preferences.groups = [.review, .mine]
        preferences.includesDrafts = false
        preferences.excludedRepos = ["me/old"]
        preferences.hiddenIDs = ["hidden"]
        let all = [pr("ok"), pr("hidden"), pr("draft", draft: true), pr("old", repo: "me/old"), pr("assigned", .assigned)]
        #expect(preferences.matching(all).map(\.id) == ["ok", "hidden"])
        #expect(preferences.served(all).map(\.id) == ["ok"])
    }

    @Test func offServesNothing() {
        var preferences = Preferences()
        preferences.isOn = false
        #expect(preferences.served([pr("a")]).isEmpty)
    }
}

@Suite struct ReadingGitHub {
    @Test func reviewsComeFirstNewestFirstAndOnce() throws {
        let snapshot = try read(#"""
        {"data":{"viewer":{"login":"me"},
         "review":{"nodes":[\#(node("r"))]},
         "mine":{"nodes":[\#(node("old", updated: "2026-01-01T00:00:00Z")),null,{},\#(node("new"))]},
         "assigned":{"nodes":[\#(node("r")),\#(node("a"))]},
         "hidden":[{"id":"x","state":"MERGED"},{"id":"y","state":"OPEN"},null]}}
        """#).get()
        #expect(snapshot.login == "me")
        #expect(snapshot.pullRequests.map(\.id) == ["r", "new", "old", "a"])
        #expect(snapshot.pullRequests.first?.group == .review)
        #expect(snapshot.closedIDs == ["x"])
        #expect(!snapshot.needsSSO)
    }

    @Test func aFullAnswerCountsEvenWithAnError() throws {
        let empty = #""review":{"nodes":[]},"mine":{"nodes":[]},"assigned":{"nodes":[]}"#
        let json = #"{"data":{"viewer":{"login":"me"},\#(empty),"hidden":[null]},"errors":[{"type":"NOT_FOUND","message":"gone"}]}"#
        #expect(try read(json, code: 1, stderr: "gh: gone").get().pullRequests.isEmpty)
    }

    @Test func aMissingSearchIsAFailureNotAnEmptyList() {
        let json = #"{"data":{"viewer":{"login":"me"},"review":null,"mine":{"nodes":[]},"assigned":{"nodes":[]}},"errors":[{"message":"Something went wrong"}]}"#
        #expect(read(json, code: 1) == .failure(.other("Something went wrong")))
    }

    @Test func singleSignOnIsNoticed() throws {
        let json = #"{"data":{"viewer":{"login":"me"},"review":{"nodes":[]},"mine":{"nodes":[]},"assigned":{"nodes":[]}}}"#
        #expect(try read(json, headers: "HTTP/2.0 200 OK\r\nX-Github-Sso: partial-results; organizations=1").get().needsSSO)
        // The header's name also stands in the list of exposed ones.
        #expect(try !read(json, headers: "HTTP/2.0 200 OK\r\nAccess-Control-Expose-Headers: ETag, X-GitHub-SSO, Link").get().needsSSO)
    }

    @Test func eachFailureIsTold() {
        #expect(failure(4, "To get started with GitHub CLI, please run:  gh auth login") == .signedOut)
        #expect(failure(1, "gh: Bad credentials (HTTP 401)", stdout: #"{"message":"Bad credentials"}"#) == .signInExpired)
        #expect(failure(1, "Post \"https://api.github.com/graphql\": dial tcp: lookup api.github.com: no such host") == .offline)
        #expect(failure(1, "error connecting to api.github.com\ncheck your internet connection") == .offline)
        #expect(failure(1, "gh: API rate limit exceeded for user ID 1. (HTTP 403)") == .rateLimited)
        #expect(failure(1, "", stdout: #"{"errors":[{"type":"RATE_LIMITED","message":"slow"}]}"#) == .rateLimited)
        #expect(failure(1, "unknown flag\nUsage") == .other("unknown flag"))
        #expect(failure(2, "") == .other("gh stopped with code 2."))
    }

    @Test func hiddenIDsCannotChangeTheQuery() {
        let query = GitHubQuery.arguments(hiddenIDs: ["PR_kwDO-a_1=", "\"]) { evil }"]).last!
        #expect(query.contains(#"nodes(ids: ["PR_kwDO-a_1="])"#))
        #expect(!query.contains("evil"))
        #expect(!GitHubQuery.arguments(hiddenIDs: []).last!.contains("hidden:"))
    }
}

@Suite struct RunningGH {
    private func fake(_ script: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "gh-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func notInstalled() async {
        #expect(await GitHubCLI(paths: ["/nowhere/gh"]).fetch(hiddenIDs: []) == .failure(.notInstalled))
    }

    @Test func aStuckGHIsStopped() async throws {
        let started = Date()
        let result = await GitHubCLI(paths: [try fake("exec sleep 20")], timeout: 0.5).fetch(hiddenIDs: [])
        #expect(result == .failure(.offline))
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func muchOutputOnBothPipesDoesNotBlock() async throws {
        let path = try fake("head -c 300000 /dev/zero | tr '\\0' 'e' >&2; head -c 300000 /dev/zero | tr '\\0' 'o'; exit 4")
        #expect(await GitHubCLI(paths: [path], timeout: 10).fetch(hiddenIDs: []) == .failure(.signedOut))
    }
}

@Suite struct Feed {
    @Test func isWellFormedWhateverTheTitle() throws {
        let xml = AtomFeed.xml([pr("a", .review, title: "Fix <b> & \"q\" \u{0}\u{8} ]]> 🎉")], updated: .now)
        let document = try XMLDocument(xmlString: xml)
        #expect(try document.nodes(forXPath: "//*[local-name()='entry']/*[local-name()='title']").first?.stringValue
            == "Review: Fix <b> & \"q\"  ]]> 🎉")
        #expect(try document.nodes(forXPath: "//*[local-name()='entry']/*[local-name()='link']/@href").first?.stringValue
            == "https://github.com/me/app/pull/1?a=1&b=2")
    }

    @Test func titlesSayWhy() {
        #expect(AtomFeed.title(pr("a", .assigned)) == "Assigned: Title")
        #expect(AtomFeed.title(pr("a", .mine)) == "Title")
        #expect(AtomFeed.title(pr("a", .mine, draft: true)) == "Draft: Title")
    }
}

@Suite struct Serving {
    private func status(_ request: String) async -> String {
        let data = await FeedServer.respond(to: request, port: 5000, path: "/secret/prs.xml") {
            FeedResponse(status: 200, body: "feed")
        }
        return String(decoding: data, as: UTF8.self)
    }

    @Test func onlyTheAddressIsServed() async {
        let good = await status("GET /secret/prs.xml HTTP/1.1\r\nHost: 127.0.0.1:5000")
        #expect(good.hasPrefix("HTTP/1.1 200 OK\r\n") && good.hasSuffix("\r\n\r\nfeed"))
        #expect(await status("GET /secret/prs.xml HTTP/1.1\r\nhost: localhost:5000").hasPrefix("HTTP/1.1 200"))
        #expect(await status("HEAD /secret/prs.xml HTTP/1.1\r\nHost: 127.0.0.1:5000").hasSuffix("\r\n\r\n"))
        #expect(await status("GET / HTTP/1.1\r\nHost: 127.0.0.1:5000").hasPrefix("HTTP/1.1 404"))
        #expect(await status("POST /secret/prs.xml HTTP/1.1\r\nHost: 127.0.0.1:5000").hasPrefix("HTTP/1.1 405"))
        #expect(await status("").hasPrefix("HTTP/1.1 403"))
    }

    @Test func aPagePosingAsThisMacIsRefused() async {
        #expect(await status("GET /secret/prs.xml HTTP/1.1\r\nHost: evil.example:5000").hasPrefix("HTTP/1.1 403"))
        #expect(await status("GET /secret/prs.xml HTTP/1.1").hasPrefix("HTTP/1.1 403"))
    }

    @Test func servesOverARealConnectionAndCanStartAgainAtOnce() async throws {
        let port = UInt16.random(in: 49152...65000)
        let body = String(repeating: "é", count: 200_000)
        for _ in 0..<3 {
            let server = try FeedServer(port: port, path: "/a.xml") { FeedResponse(status: 200, body: body) }
            #expect(throws: FeedServer.Problem.portTaken) {
                try FeedServer(port: port, path: "/a.xml") { FeedResponse(status: 200, body: "") }
            }
            let (data, _) = try await URLSession(configuration: .ephemeral)
                .data(from: URL(string: "http://127.0.0.1:\(port)/a.xml")!)
            #expect(String(decoding: data, as: UTF8.self) == body)
            withExtendedLifetime(server) {}
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
