import PRFeedCore
import SwiftUI

/// What the top of the menu says about the GitHub CLI, and how to fix it.
struct Status {
    enum Level { case good, warning, off, waiting }

    var level: Level
    var title: String
    var detail: String?
    /// A command to run in a terminal.
    var command: String?
    var link: (title: String, url: URL)?

    @MainActor
    init(_ model: FeedModel) {
        level = .warning
        guard model.preferences.isOn else {
            level = .off
            title = "Off"
            detail = "The feed is empty, so your reader clears its list the next time it refreshes."
            return
        }
        switch model.problem {
        case nil:
            guard let snapshot = model.snapshot else {
                level = .waiting
                title = "Checking GitHub…"
                return
            }
            if snapshot.needsSSO {
                title = "Some pull requests may be missing"
                detail = "One of your organizations needs a single sign-on. Run this in a terminal:"
                command = "gh auth refresh -h github.com"
            } else {
                level = .good
                title = "Signed in as \(snapshot.login)"
            }
        case .notInstalled:
            title = "GitHub CLI isn’t installed"
            detail = "PR Feed uses it to sign in to GitHub. Install it with Homebrew, or download it:"
            command = "brew install gh"
            link = ("Download", URL(string: "https://cli.github.com")!)
        case .signedOut:
            title = "GitHub CLI isn’t signed in"
            detail = "Run this in a terminal, then check again:"
            command = "gh auth login -h github.com"
        case .signInExpired:
            title = "Your GitHub sign-in has expired"
            detail = "Sign in again in a terminal, then check again:"
            command = "gh auth login -h github.com"
        case .offline:
            title = "Can’t reach GitHub"
            detail = "PR Feed tries again every minute."
        case .rateLimited:
            title = "GitHub asked to slow down"
            detail = "Too many requests from your account. PR Feed tries again every minute."
        case .other(let message):
            title = "GitHub CLI reported a problem"
            detail = message
        }
        if model.problem != nil, let last = model.lastSuccess {
            detail = [detail, "Showing the list from \(last.formatted(date: .omitted, time: .shortened))."]
                .compactMap { $0 }.joined(separator: command == nil ? " " : "\n")
        }
    }
}

extension Status.Level {
    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .off: "pause.circle.fill"
        case .waiting: "circle.dotted"
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .warning: .orange
        case .off, .waiting: .secondary
        }
    }
}
