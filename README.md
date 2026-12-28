# PR Feed

A Mac menu bar app that turns your open GitHub pull requests into an Atom feed on your own Mac, for feed readers such as [Search](https://github.com/driceroland/Search)'s live folders.

It asks GitHub through the [GitHub CLI](https://cli.github.com), so it never sees or stores a token. It needs macOS 14 or later, and `gh` signed in (`gh auth login`).

## Use it with Search

1. Click PR Feed in the menu bar, then **Copy Feed Address**.
2. In Search, turn on **Pinned rows** in Settings › Spaces & Pins.
3. Right-click a pinned row, choose **New Live Folder…** and paste the address.

Search shows the first 12 pull requests and refreshes every 30 minutes, or when you choose Refresh in the folder's menu.

## How it behaves

- GitHub is checked every minute, and when you open the menu. Nothing is checked while PR Feed is off.
- Every pull request your settings allow is in the feed until you uncheck it. An unchecked one stays out until it is closed or merged.
- **Off** serves an empty feed, so the reader clears its list. If you quit, the reader can't reach the feed and keeps its last list.
- If a check fails, the feed keeps the last good list.
- The feed is only reachable from this Mac, at an address that is hard to guess.

## Build

`./build.sh` makes `build/PR Feed.app`. `swift test` runs the tests.

## License

[MIT](LICENSE)
