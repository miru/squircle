import SquircleServers
import SquircleSettings
import SwiftUI

/// The form to add a server or to change a saved one.
struct ServerEditor: View {
    @State var draft: ServerDraft
    /// Whether a password is saved for the server already.
    let hasSavedPassword: Bool
    /// Saves the draft. Returns what went wrong, or `nil` when it worked.
    let save: (ServerDraft) -> String?

    @State private var problem: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsModel.self) private var settings

    var body: some View {
        let strings = settings.strings
        Form {
            Section {
                TextField(strings(.serverName), text: $draft.name, prompt: Text(strings(.optional)))
                TextField(strings(.server), text: $draft.host, prompt: Text("irc.example.net"))
                TextField(strings(.port), text: $draft.port)
                Toggle(strings(.useTLS), isOn: $draft.useTls)
            }
            Section {
                SecureField(
                    strings(.serverPassword),
                    text: $draft.password,
                    prompt: Text(strings(hasSavedPassword ? .savedPasswordPrompt : .serverPasswordPrompt))
                )
                .disabled(draft.forgetsPassword)
                if hasSavedPassword {
                    Toggle(strings(.removeSavedPassword), isOn: $draft.forgetsPassword)
                }
            } footer: {
                Text(strings(.passwordNote))
            }
            Section {
                TextField(strings(.nickname), text: $draft.nick)
                TextField(
                    strings(.otherNicknames),
                    text: $draft.altNicks,
                    prompt: Text(strings(.otherNicknamesPrompt))
                )
                TextField(strings(.loginName), text: $draft.username, prompt: Text(strings(.optional)))
                TextField(strings(.realName), text: $draft.realname, prompt: Text(strings(.optional)))
            }
            Section {
                TextField(strings(.channels), text: $draft.channels, prompt: Text(strings(.channelsPrompt)))
                Toggle(strings(.connectAtLaunch), isOn: $draft.connectsAtLaunch)
                Toggle(strings(.reconnectAutomatically), isOn: $draft.reconnects)
            }
            Section {
                Picker(strings(.sendEncoding), selection: $draft.sendEncoding) {
                    ForEach(TextEncodingChoice.allCases) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
                Picker(strings(.receiveEncoding), selection: $draft.receiveEncoding) {
                    ForEach(TextEncodingChoice.allCases) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
            } header: {
                Text(strings(.textEncoding))
            } footer: {
                Text(strings(.textEncodingNote))
            }
        }
        .formStyle(.grouped)
        .onChange(of: draft.useTls) { _, useTls in
            // Follow the usual port unless another one was typed.
            if useTls, draft.port == "6667" { draft.port = "6697" }
            if !useTls, draft.port == "6697" { draft.port = "6667" }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                if let problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
                Spacer()
                Button(strings(.cancel), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(strings(.save)) {
                    if let failure = save(draft) {
                        problem = failure
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.profile() == nil)
            }
            .padding()
        }
        .frame(minWidth: 480, idealWidth: 520, minHeight: 560)
    }
}
