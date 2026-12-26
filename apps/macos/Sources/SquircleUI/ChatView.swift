import SquircleSession
import SwiftUI

/// What has happened on the connection, and a field to type into.
struct ChatView: View {
    @Bindable var model: ConnectionModel

    @State private var input = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.lines) { line in
                            LineView(line: line).id(line.id)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.lines.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("Target", text: $model.target, prompt: Text("#channel"))
                    .frame(width: 140)
                TextField("Message", text: $input, prompt: Text("Message, or /command"))
                    .focused($inputFocused)
                    .onSubmit(send)
            }
            .textFieldStyle(.roundedBorder)
            .padding(8)
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Disconnect") { model.disconnect() }
            }
        }
        .onAppear { inputFocused = true }
    }

    private var title: String {
        switch model.phase {
        case .registered(let nick): nick
        case .connecting: "Connecting…"
        case .idle, .disconnected: "Squircle"
        }
    }

    private func send() {
        model.submit(input)
        input = ""
    }
}

private struct LineView: View {
    let line: ChatLine

    var body: some View {
        Text(line.text)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var color: Color {
        switch line.kind {
        case .message: .primary
        case .status: .secondary
        case .error: .red
        }
    }
}
