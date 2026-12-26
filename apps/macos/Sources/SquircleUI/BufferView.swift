import SquircleSession
import SwiftUI

/// What has been said on one page, and a field to type into.
struct BufferView: View {
    let model: ConnectionModel
    let buffer: Buffer
    /// What is being typed on this page and has not been sent.
    @Binding var input: String

    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let topic = buffer.topic {
                Text(topic)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(buffer.lines) { line in
                            LineView(line: line).id(line.id)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: buffer.lines.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            // A fresh scroll position for each page.
            .id(buffer.id)
            Divider()
            TextField("Message", text: $input, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onSubmit(send)
                .padding(8)
        }
        .onAppear { inputFocused = true }
        .onChange(of: buffer.id) { inputFocused = true }
    }

    private var prompt: String {
        switch buffer.kind {
        case .server: "/command, such as /join #channel"
        case .channel, .query: "Message \(buffer.name), or /command"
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
        case .event, .status: .secondary
        case .error: .red
        }
    }
}
