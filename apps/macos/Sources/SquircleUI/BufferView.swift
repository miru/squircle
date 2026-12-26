import SquircleSession
import SquircleSettings
import SwiftUI

/// What has been said on one page, and a field to type into.
struct BufferView: View {
    let model: ConnectionModel
    let buffer: Buffer
    /// What is being typed on this page and has not been sent.
    @Binding var input: String

    @FocusState private var inputFocused: Bool

    @Environment(SettingsModel.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let chosen = settings.settings
        let colors = ThemeColors(theme: chosen.theme, scheme: scheme)
        let font = chosen.chatSwiftUIFont
        VStack(spacing: 0) {
            if let topic = buffer.topic {
                Text(topic)
                    .font(.callout)
                    .foregroundStyle(colors.secondaryText)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: chosen.lineSpacing) {
                        ForEach(buffer.lines) { line in
                            LineView(
                                line: line, font: font, spacing: chosen.lineSpacing,
                                colors: colors
                            )
                            .id(line.id)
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
            TextField(settings.strings(.message), text: $input, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .font(font)
                .focused($inputFocused)
                .onSubmit(send)
                .padding(8)
        }
        .background {
            // The theme's colour behind the whole page; the system theme
            // keeps the window's own.
            if let background = colors.background { background }
        }
        .onAppear { inputFocused = true }
        .onChange(of: buffer.id) { inputFocused = true }
    }

    private var prompt: String {
        switch buffer.kind {
        case .server: settings.strings(.commandPrompt)
        case .channel, .query: settings.strings.messagePrompt(for: buffer.name)
        }
    }

    private func send() {
        model.submit(input)
        input = ""
    }
}

private struct LineView: View {
    let line: ChatLine
    let font: Font
    /// Extra space between the rows of a line that wraps.
    let spacing: Double
    let colors: ThemeColors

    var body: some View {
        Text(line.text)
            .font(font)
            .lineSpacing(spacing)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var color: Color {
        switch line.kind {
        case .message: colors.text
        case .event, .status: colors.secondaryText
        case .error: colors.error
        }
    }
}
