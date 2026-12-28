import Foundation

public enum AtomFeed {
    /// Readers show little more than the title, so it says why a pull request
    /// is there.
    public static func title(_ pr: PullRequest) -> String {
        switch pr.group {
        case .review: "Review: \(pr.title)"
        case .assigned: "Assigned: \(pr.title)"
        case .mine: pr.isDraft ? "Draft: \(pr.title)" : pr.title
        }
    }

    public static func xml(_ pullRequests: [PullRequest], updated: Date) -> String {
        let entries = pullRequests.map { pr in
            """
              <entry>
                <id>\(escape(pr.url.absoluteString))</id>
                <title>\(escape(title(pr)))</title>
                <link rel="alternate" type="text/html" href="\(escape(pr.url.absoluteString))"/>
                <updated>\(pr.updatedAt.formatted(.iso8601))</updated>
                <summary>\(escape("\(pr.repo) #\(pr.number)"))</summary>
              </entry>

            """
        }.joined()
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <id>urn:pr-feed</id>
          <title>Pull Requests</title>
          <author><name>PR Feed</name></author>
          <updated>\(updated.formatted(.iso8601))</updated>
        \(entries)</feed>

        """
    }

    /// Control characters aren't allowed in XML even escaped, and one would
    /// end the feed early.
    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n", "\r": out += " "
            case _ where scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF: continue
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
