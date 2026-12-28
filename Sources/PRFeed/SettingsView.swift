import PRFeedCore
import SwiftUI

struct SettingsView: View {
    let model: FeedModel

    var body: some View {
        Form {
            Section("Include") {
                ForEach(PullRequestGroup.allCases, id: \.self) { group in
                    Toggle(group.heading, isOn: Binding(
                        get: { model.preferences.groups.contains(group) },
                        set: { on in model.change { if on { $0.groups.insert(group) } else { $0.groups.remove(group) } } }))
                }
                Toggle("Drafts", isOn: Binding(get: { model.preferences.includesDrafts },
                                               set: { on in model.change { $0.includesDrafts = on } }))
            }
            Section {
                HStack {
                    Text(model.address).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).accessibilityLabel("Feed address")
                    Spacer()
                    Button("Copy") { model.copyAddress() }
                }
            } header: {
                Text("Feed")
            } footer: {
                footnote("In Search, choose New Live Folder… in a pinned row’s menu and paste this address. It only works on this Mac. Keep it private: any program here that has it can read the titles of your pull requests.")
            }
            Section {
                Toggle("Start at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            } footer: {
                if let note = model.loginNote { footnote(note) }
            }
            Section {
                if model.repos.isEmpty {
                    Text("Repositories with open pull requests appear here.").foregroundStyle(.secondary)
                }
                ForEach(model.repos, id: \.self) { repo in
                    Toggle(repo, isOn: Binding(
                        get: { !model.preferences.excludedRepos.contains(repo) },
                        set: { on in model.change { if on { $0.excludedRepos.remove(repo) } else { $0.excludedRepos.insert(repo) } } }))
                }
            } header: {
                Text("Repositories")
            } footer: {
                footnote("New repositories are included until you turn them off.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .frame(minHeight: 420, idealHeight: 560)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
