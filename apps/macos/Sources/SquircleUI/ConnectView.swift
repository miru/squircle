import SquircleSession
import SwiftUI

/// Asks where to connect and under which nickname.
struct ConnectView: View {
    let model: ConnectionModel
    /// Why the last connection ended, if there was one.
    let notice: String?
    /// What has been typed. It belongs to the window, so that it is still
    /// there when this form comes back after a connection ends.
    @Binding var draft: ConnectionDraft

    var body: some View {
        Form {
            Section {
                TextField("Server", text: $draft.host, prompt: Text("irc.example.net"))
                TextField("Port", text: $draft.port)
                Toggle("Use TLS", isOn: $draft.useTls)
                SecureField(
                    "Server password",
                    text: $draft.serverPassword,
                    prompt: Text("optional; for ZNC, user:password")
                )
            }
            Section {
                TextField("Nickname", text: $draft.nick)
                TextField("Channel", text: $draft.channel, prompt: Text("#channel (optional)"))
            }
            Section {
                Picker("Send text as", selection: $draft.sendEncoding) {
                    ForEach(TextEncodingChoice.allCases) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
                Picker("Read other text as", selection: $draft.receiveEncoding) {
                    ForEach(TextEncodingChoice.allCases) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
            } header: {
                Text("Text encoding")
            } footer: {
                Text("Received text that is valid UTF-8 is always read as UTF-8. Japanese networks often use ISO-2022-JP.")
            }
            if let notice {
                Section {
                    Text("Disconnected: \(notice)")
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
                Button("Connect", action: connect)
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
