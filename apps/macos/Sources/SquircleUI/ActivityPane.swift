import AppKit
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// What is said on the pages that are not on screen, of every server, in
/// a strip below the page being read. A click on a line shows its page.
struct ActivityPane: View {
    let workspace: Workspace

    /// Kept between starts of the app, like the size of a window.
    @AppStorage("otherChannelsPaneShown") private var shown = true
    @AppStorage("otherChannelsPaneHeight") private var height = ActivityPane.defaultHeight
    /// The height when the user started dragging the title bar.
    @State private var heightBeforeDrag: Double?
    @State private var resizeCursorShown = false

    @Environment(SettingsModel.self) private var settings
    @Environment(\.colorScheme) private var scheme

    private static let defaultHeight = 130.0
    private static let heights = 48.0...600.0

    var body: some View {
        let colors = ThemeColors(theme: settings.settings.theme, scheme: scheme)
        VStack(spacing: 0) {
            Divider()
            titleBar(colors: colors)
            if shown {
                Divider()
                lines(colors: colors)
                    .frame(
                        minHeight: Self.heights.lowerBound,
                        idealHeight: clamped(height),
                        maxHeight: clamped(height)
                    )
            }
        }
        .background {
            if let background = colors.background { background }
        }
        .onDisappear(perform: hideResizeCursor)
    }

    private func titleBar(colors: ThemeColors) -> some View {
        let strings = settings.strings
        return HStack(spacing: 10) {
            Text(strings(.otherChannels))
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(colors.secondaryText)
            Spacer()
            if shown, !workspace.activity.entries.isEmpty {
                Button {
                    workspace.activity.clear()
                } label: {
                    Image(systemName: "trash")
                }
                .help(strings(.otherChannelsClear))
                .accessibilityLabel(strings(.otherChannelsClear))
            }
            Button {
                shown.toggle()
                hideResizeCursor()
            } label: {
                Image(systemName: shown ? "chevron.down" : "chevron.up")
            }
            .help(strings(shown ? .otherChannelsHide : .otherChannelsShow))
            .accessibilityLabel(strings(shown ? .otherChannelsHide : .otherChannelsShow))
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .contentShape(Rectangle())
        // Dragging the title bar up or down changes the height.
        .gesture(resize, isEnabled: shown)
        .onHover { inside in
            if inside, shown { showResizeCursor() } else { hideResizeCursor() }
        }
    }

    @ViewBuilder
    private func lines(colors: ThemeColors) -> some View {
        let chosen = settings.settings
        let entries = workspace.otherActivity
        if entries.isEmpty {
            Text(settings.strings(.otherChannelsEmpty))
                .font(.callout)
                .foregroundStyle(colors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // With one server, its name on every line would say nothing.
            let severalServers = workspace.servers.profiles.count > 1
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: chosen.lineSpacing) {
                        ForEach(entries) { entry in
                            ActivityRow(
                                entry: entry,
                                serverName: severalServers
                                    ? workspace.servers.profile(entry.place.server)?.displayName
                                    : nil,
                                font: chosen.chatSwiftUIFont,
                                spacing: chosen.lineSpacing,
                                colors: colors,
                                open: { workspace.select(entry.place) }
                            )
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: entries.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }

    private var resize: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                let start = heightBeforeDrag ?? clamped(height)
                heightBeforeDrag = start
                // Up makes it taller.
                height = clamped(start - drag.translation.height)
            }
            .onEnded { _ in heightBeforeDrag = nil }
    }

    private func clamped(_ value: Double) -> Double {
        min(max(value, Self.heights.lowerBound), Self.heights.upperBound)
    }

    private func showResizeCursor() {
        guard !resizeCursorShown else { return }
        resizeCursorShown = true
        NSCursor.resizeUpDown.push()
    }

    private func hideResizeCursor() {
        guard resizeCursorShown else { return }
        resizeCursorShown = false
        NSCursor.pop()
    }
}

/// One thing said elsewhere: when, where, and the line itself.
private struct ActivityRow: View {
    let entry: ActivityFeed.Entry
    /// The server's name, when it is worth showing.
    let serverName: String?
    let font: Font
    /// Extra space between the rows of a line that wraps.
    let spacing: Double
    let colors: ThemeColors
    /// Shows the page the line was said on.
    let open: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            Text(line)
                .font(font)
                .lineSpacing(spacing)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
                .background(
                    colors.text.opacity(hovered ? 0.08 : 0),
                    in: RoundedRectangle(cornerRadius: 4)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(entry.text)
    }

    /// The parts of the line, each in its colour, as one text so that it
    /// wraps as one.
    private var line: AttributedString {
        var time = AttributedString(Self.clock(entry.time) + "  ")
        time.swiftUI.foregroundColor = colors.secondaryText
        var place = AttributedString(entry.bufferName)
        place.swiftUI.foregroundColor = colors.accent ?? Color.accentColor
        place.swiftUI.font = font.weight(.semibold)
        var server = AttributedString(serverName.map { " (\($0))" } ?? "")
        server.swiftUI.foregroundColor = colors.secondaryText
        var text = AttributedString("  " + entry.text)
        text.swiftUI.foregroundColor = colors.text
        return time + place + server + text
    }

    /// Hours and minutes on the user's clock, always as `09:05`.
    private static func clock(_ time: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        func twoDigits(_ value: Int?) -> String {
            let digits = String(value ?? 0)
            return digits.count < 2 ? "0" + digits : digits
        }
        return twoDigits(parts.hour) + ":" + twoDigits(parts.minute)
    }
}
