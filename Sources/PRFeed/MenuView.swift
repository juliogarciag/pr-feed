import PRFeedCore
import SwiftUI

struct MenuView: View {
    /// How many Search shows in one live folder.
    static let searchLimit = 12

    let model: FeedModel
    let openSettings: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PR Feed").font(.headline)
                Spacer()
                Toggle("Serve the feed", isOn: Binding(get: { model.preferences.isOn },
                                                       set: { on in model.change { $0.isOn = on } }))
                    .toggleStyle(.switch).labelsHidden()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            StatusView(model: model).padding(.horizontal, 14).padding(.bottom, 10)
            Divider()
            list
            Divider()
            footer
        }
        .frame(width: 340)
    }

    @ViewBuilder private var list: some View {
        if model.matching.isEmpty {
            Text(emptyText)
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 20)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(PullRequestGroup.allCases, id: \.self) { group in
                        let found = model.matching.filter { $0.group == group }
                        if !found.isEmpty {
                            Text(group.heading).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(found) { PullRequestRow(model: model, pr: $0) }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(height: listHeight)
            .disabled(!model.preferences.isOn)
        }
    }

    /// A scroll view takes any height it's given, and a menu's window sizes
    /// itself to its content, so the list says how tall it is.
    private var listHeight: CGFloat {
        let headings = Set(model.matching.map(\.group)).count
        return min(CGFloat(model.matching.count) * 40 + CGFloat(headings) * 32 + 8, 400)
    }

    private var emptyText: String {
        if !model.preferences.isOn { return "Turn PR Feed on to see your pull requests." }
        if model.snapshot == nil { return model.problem == nil ? "Looking for your pull requests…" : "No pull requests to show yet." }
        return model.all.isEmpty ? "You have no open pull requests." : "Your settings leave out every open pull request."
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.preferences.isOn, !model.matching.isEmpty {
                Text(countText).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(copied ? "Copied" : "Copy Feed Address") {
                    model.copyAddress()
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { model.checkNow() }
                    .disabled(model.isChecking || !model.preferences.isOn).help("Check GitHub now")
                Button("Settings", systemImage: "gearshape", action: openSettings).help("Settings")
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.help("Quit PR Feed")
            }
            .labelStyle(FooterLabel())
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var countText: String {
        let served = model.served.count
        let count = "\(served) of \(model.matching.count) in the feed."
        return served > Self.searchLimit ? "\(count) Search shows the first \(Self.searchLimit)." : count
    }
}

/// Icons alone for the buttons that have one.
private struct FooterLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.icon }
}

private struct PullRequestRow: View {
    let model: FeedModel
    let pr: PullRequest
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { model.isServed(pr) }, set: { model.setServed($0, pr) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(pr.title).lineLimit(1).truncationMode(.tail)
                    Text("\(pr.repo) #\(String(pr.number))\(pr.isDraft ? " · Draft" : "")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            .help(pr.title)
            Button("Open on GitHub", systemImage: "arrow.up.right") { NSWorkspace.shared.open(pr.url) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Open on GitHub")
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 14).frame(height: 38)
        .background(hovering ? Color.primary.opacity(0.06) : .clear)
        .onHover { hovering = $0 }
    }
}

private struct StatusView: View {
    let model: FeedModel

    var body: some View {
        let status = Status(model)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: status.level.symbol).foregroundStyle(status.level.color).accessibilityHidden(true)
                Text(status.title)
                Spacer(minLength: 4)
                if status.level == .good, let last = model.lastSuccess {
                    Text(last, format: .dateTime.hour().minute()).foregroundStyle(.secondary).help("Last checked")
                }
            }
            if let detail = status.detail {
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let command = status.command { CommandView(command: command) }
            if status.level == .warning {
                HStack {
                    Button("Check Again") { model.checkNow() }.disabled(model.isChecking)
                    if let link = status.link { Link(link.title, destination: link.url) }
                }
            }
            if let server = serverText {
                Label(server, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Use Another Port") { model.useAnotherPort() }
                    .help("Changes the feed’s address, so it has to be added to your reader again")
            }
        }
        .font(.callout)
    }

    private var serverText: String? {
        switch model.serverProblem {
        case .portTaken: "Another program is using port \(String(model.port)), so the feed can’t be read."
        case .failed(let message): "The feed can’t be read: \(message)"
        case nil: nil
        }
    }
}

private struct CommandView: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack {
            Text(command).font(.callout.monospaced()).textSelection(.enabled)
            Spacer()
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }
}

extension PullRequestGroup {
    var heading: String {
        switch self {
        case .review: "Needs my review"
        case .mine: "Mine"
        case .assigned: "Assigned to me"
        }
    }
}
