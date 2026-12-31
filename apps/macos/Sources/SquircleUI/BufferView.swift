import AppKit
import Foundation
import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// What has been said on one page, and a field to type into.
struct BufferView: View {
    let model: ConnectionModel
    let buffer: Buffer
    let desk: CommandDesk
    let place: Workspace.Place
    /// What is being typed on this page and has not been sent.
    @Binding var input: String
    /// What was sent from this page.
    @Binding var history: InputHistory
    @State private var completion = NameCompletion()

    @FocusState private var inputFocused: Bool

    @Environment(SettingsModel.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let chosen = settings.settings
        let colors = ThemeColors(theme: chosen.theme, scheme: scheme)
        let font = chosen.chatSwiftUIFont
        let strings = settings.strings
        // The user's own clock and time zone, whatever the server's.
        let calendar = Calendar.current
        VStack(spacing: 0) {
            if let topic = buffer.topic {
                Text(Links.linked(topic))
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
                        ForEach(rows(calendar: calendar)) { row in
                            VStack(alignment: .leading, spacing: chosen.lineSpacing) {
                                if row.startsDay {
                                    DayHeading(
                                        text: strings.dayHeading(
                                            for: row.line.time, calendar: calendar
                                        ),
                                        colors: colors
                                    )
                                }
                                LineView(
                                    line: row.line,
                                    clock: LineTime.clock(row.line.time, calendar: calendar),
                                    fullTime: strings.fullTime(
                                        for: row.line.time, calendar: calendar
                                    ),
                                    font: font, spacing: chosen.lineSpacing,
                                    colors: colors
                                )
                            }
                            .id(row.id)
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
            HStack(spacing: 6) {
                commandMenu
                TextField(settings.strings(.message), text: $input, prompt: Text(prompt))
                    .textFieldStyle(.roundedBorder)
                    .font(font)
                    .focused($inputFocused)
                    .onSubmit(send)
                    .onKeyPress(keys: [.upArrow, .downArrow, .tab], phases: [.down, .repeat]) {
                        pressed($0)
                    }
            }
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

    /// The lines, each with whether the day is to be named above it.
    private func rows(calendar: Calendar) -> [Row] {
        var previous: Date?
        return buffer.lines.map { line in
            defer { previous = line.time }
            return Row(
                line: line,
                startsDay: LineTime.startsDay(line.time, after: previous, calendar: calendar)
            )
        }
    }

    private var prompt: String {
        switch buffer.kind {
        case .server: settings.strings(.commandPrompt)
        case .channel, .query: settings.strings.messagePrompt(for: DisplayText.safeName(buffer.name))
        }
    }

    /// Every command that can be typed after a slash, for this page.
    private var commandMenu: some View {
        Menu {
            if buffer.kind != .server {
                CommandItems(desk: desk, kinds: [.action], place: place)
                Divider()
            }
            if buffer.kind == .channel {
                CommandItems(desk: desk, kinds: CommandKind.forChannels, place: place)
                Divider()
            }
            CommandItems(desk: desk, kinds: CommandKind.forPeople, place: place)
            Divider()
            CommandItems(desk: desk, kinds: CommandKind.forServers, place: place)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(settings.strings(.commands))
        .accessibilityLabel(settings.strings(.commands))
    }

    private func send() {
        // Text that is too long to send stays, to be shortened.
        let line = input
        let target = buffer.kind == .server ? "" : buffer.name
        if model.submit(line) {
            input = ""
            if !TypedPassword.shouldExcludeFromHistory(line, target: target) {
                history.add(line)
            }
        }
    }

    /// Up and down go through what was sent before, and Tab finishes a
    /// name. Whatever finds nothing to do leaves the key to macOS.
    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        // While a Japanese word is being converted, the keys choose among
        // its candidates. An arrow key always comes with modifiers of its
        // own, so only those that are held down are looked for.
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
              !editor.hasMarkedText(),
              press.modifiers.isDisjoint(with: [.shift, .control, .option, .command])
        else { return .ignored }
        switch press.key {
        case .upArrow:
            guard let line = history.older(than: input) else { return .ignored }
            show(line, cursor: line.utf16.count, in: editor)
        case .downArrow:
            guard let line = history.newer() else { return .ignored }
            show(line, cursor: line.utf16.count, in: editor)
        case .tab:
            let selected = editor.selectedRange()
            guard selected.length == 0, let found = completion.next(
                in: editor.string, cursor: selected.location, among: names, rule: model.nameCase
            ) else { return .ignored }
            show(found.text, cursor: found.cursor, in: editor)
        default:
            return .ignored
        }
        return .handled
    }

    /// The names that Tab finishes: who is here, and the channels.
    private var names: [String] {
        let people = buffer.kind == .query ? [buffer.name] : buffer.members.map(\.nick)
        return people + model.buffers.filter { $0.kind == .channel }.map(\.name)
    }

    /// Puts text into the field the way typing does, so that it can be
    /// undone.
    private func show(_ text: String, cursor: Int, in editor: NSTextView) {
        let all = NSRange(location: 0, length: editor.string.utf16.count)
        editor.insertText(text, replacementRange: all)
        editor.setSelectedRange(NSRange(location: cursor, length: 0))
    }
}

/// One line as it is listed.
private struct Row: Identifiable {
    let line: ChatLine
    /// Whether it is on another day than the line above it.
    let startsDay: Bool

    var id: Int { line.id }
}

/// The name of a day, between the last line of one day and the first of
/// the next.
private struct DayHeading: View {
    let text: String
    let colors: ThemeColors

    var body: some View {
        HStack(spacing: 10) {
            rule
            Text(text)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(colors.secondaryText)
                .lineLimit(1)
                .fixedSize()
            rule
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var rule: some View {
        Rectangle()
            .fill(colors.secondaryText.opacity(0.3))
            .frame(height: 1)
    }
}

private struct LineView: View {
    let line: ChatLine
    /// When it was said, as hours and minutes.
    let clock: String
    /// The same with the day and the seconds, shown on resting the
    /// pointer on the time.
    let fullTime: String
    let font: Font
    /// Extra space between the rows of a line that wraps.
    let spacing: Double
    let colors: ThemeColors

    var body: some View {
        // The time in a column of its own, so that a line that wraps
        // stays clear of it and the words line up.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(clock)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(colors.secondaryText.opacity(0.75))
                .help(fullTime)
                .accessibilityLabel(fullTime)
            Text(Links.linked(line.text))
                .font(font)
                .lineSpacing(spacing)
                .foregroundStyle(color)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var color: Color {
        switch line.kind {
        case .message: colors.text
        case .event, .status: colors.secondaryText
        case .error: colors.error
        }
    }
}
