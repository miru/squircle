import SquircleSession
import SquircleSettings
import SwiftUI

/// Asks where to connect and under which nickname.
struct ConnectView: View {
    let model: ConnectionModel
    /// Why the last connection ended, if there was one.
    let notice: String?
    /// What has been typed. It belongs to the window, so that it is still
    /// there when this form comes back after a connection ends.
    @Binding var draft: ConnectionDraft

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        let strings = settings.strings
        Form {
            Section {
                TextField(strings(.server), text: $draft.host, prompt: Text("irc.example.net"))
                TextField(strings(.port), text: $draft.port)
                Toggle(strings(.useTLS), isOn: $draft.useTls)
                SecureField(
                    strings(.serverPassword),
                    text: $draft.serverPassword,
                    prompt: Text(strings(.serverPasswordPrompt))
                )
            }
            Section {
                TextField(strings(.nickname), text: $draft.nick)
                TextField(
                    strings(.channel), text: $draft.channel,
                    prompt: Text(strings(.channelPrompt))
                )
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
            if let notice {
                Section {
                    Text(strings.disconnected(reason: notice))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: draft.useTls) { _, useTls in
            // Follow the usual port unless another one was typed.
            if useTls, draft.port == "6667" { draft.port = "6697" }
            if !useTls, draft.port == "6697" { draft.port = "6667" }
        }
        .onSubmit(connect)
        // The password is not kept: once a connection is under way and this
        // form goes away, it is forgotten and has to be typed again. It is
        // cleared here and not in `connect`, so that a second Return cannot
        // start a connection without it.
        .onDisappear { draft.serverPassword = "" }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button(strings(.connect), action: connect)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.settings() == nil)
            }
            .padding()
        }
    }

    private func connect() {
        guard let settings = draft.settings() else { return }
        model.connect(settings: settings, joining: draft.channelToJoin)
    }
}
