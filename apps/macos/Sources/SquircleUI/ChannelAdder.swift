import SquircleSession
import SquircleSettings
import SwiftUI

/// The form to add a channel to one server.
struct ChannelAdder: View {
    /// The server the channel is added to, as the list calls it.
    let serverName: String
    /// Adds the channel typed.
    let add: (String) -> Void

    @State private var name = ""
    @FocusState private var focused: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsModel.self) private var settings

    var body: some View {
        let strings = settings.strings
        VStack(alignment: .leading, spacing: 12) {
            Text(strings.addChannelTitle(server: serverName))
                .font(.headline)
            TextField(strings(.channels), text: $name, prompt: Text(verbatim: "#channel"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
            Text(strings(.addChannelNote))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(strings(.cancel), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(strings(.add), action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(ChannelName.normalized(name) == nil)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { focused = true }
    }

    private func submit() {
        guard ChannelName.normalized(name) != nil else { return }
        add(name)
        dismiss()
    }
}
