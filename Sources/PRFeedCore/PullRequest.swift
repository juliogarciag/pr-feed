import Foundation

/// Why a pull request is in the list. The order is the feed's order, and the
/// first match wins when a pull request belongs to more than one.
public enum PullRequestGroup: String, CaseIterable, Codable, Sendable {
    case review, mine, assigned
}

public struct PullRequest: Identifiable, Equatable, Sendable {
    public var id: String
    public var number: Int
    public var title: String
    public var url: URL
    public var repo: String
    public var isDraft: Bool
    public var updatedAt: Date
    public var group: PullRequestGroup

    public init(id: String, number: Int, title: String, url: URL, repo: String,
                isDraft: Bool, updatedAt: Date, group: PullRequestGroup) {
        self.id = id
        self.number = number
        self.title = title
        self.url = url
        self.repo = repo
        self.isDraft = isDraft
        self.updatedAt = updatedAt
        self.group = group
    }
}

/// What the user chose. Everything that matches is included; `hiddenIDs` are
/// the pull requests unchecked by hand.
public struct Preferences: Codable, Equatable, Sendable {
    public var isOn = true
    public var groups: Set<PullRequestGroup> = Set(PullRequestGroup.allCases)
    public var includesDrafts = true
    public var excludedRepos: Set<String> = []
    public var hiddenIDs: [String] = []

    public init() {}

    /// The pull requests the settings let through, checked or not.
    public func matching(_ all: [PullRequest]) -> [PullRequest] {
        all.filter {
            groups.contains($0.group) && (includesDrafts || !$0.isDraft) && !excludedRepos.contains($0.repo)
        }
    }

    /// The ones the feed serves.
    public func served(_ all: [PullRequest]) -> [PullRequest] {
        guard isOn else { return [] }
        let hidden = Set(hiddenIDs)
        return matching(all).filter { !hidden.contains($0.id) }
    }
}
