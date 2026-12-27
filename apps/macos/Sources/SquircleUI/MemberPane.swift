import AppKit
import SquircleSession
import SquircleSettings
import SwiftUI

/// Who is in the channel being read, in a strip to the right of it: those
/// of the highest rank first, each with the symbol of their rank.
struct MemberPane: View {
    let buffer: Buffer
    /// Our own nickname, to tell our line from the others.
    let ownNick: String?

    /// Kept between starts of the app, like the size of a window.
    @AppStorage(MemberPane.widthKey) private var width = MemberPane.defaultWidth
    /// The width when the user started dragging the edge.
    @State private var widthBeforeDrag: Double?
    @State private var resizeCursorShown = false

    @Environment(SettingsModel.self) private var settings
    @Environment(\.colorScheme) private var scheme

    /// Whether the pane is shown. The button in the toolbar changes it.
    static let shownKey = "memberPaneShown"
    private static let widthKey = "memberPaneWidth"
    private static let defaultWidth = 150.0
    private static let widths = 90.0...360.0

    var body: some View {
        let colors = ThemeColors(theme: settings.settings.theme, scheme: scheme)
        HStack(spacing: 0) {
            Divider()
            VStack(spacing: 0) {
                titleBar(colors: colors)
                Divider()
                list(colors: colors)
            }
        }
        .frame(width: clamped(width))
        .background {
            if let background = colors.background { background }
        }
        // Dragging the left edge changes the width.
        .overlay(alignment: .leading) { edge }
        .onDisappear(perform: hideResizeCursor)
    }

    private func titleBar(colors: ThemeColors) -> some View {
        HStack(spacing: 6) {
            Text(settings.strings(.members))
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(colors.secondaryText)
            Spacer(minLength: 0)
            if !buffer.members.isEmpty {
                Text(String(buffer.members.count))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(colors.secondaryText)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 24)
    }

    @ViewBuilder
    private func list(colors: ThemeColors) -> some View {
        let chosen = settings.settings
        if buffer.members.isEmpty {
            // While the server is still listing everyone, nothing: the
            // list is there a moment later.
            Text(buffer.isJoined ? "" : settings.strings(.membersNotJoined))
                .font(.callout)
                .foregroundStyle(colors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: max(2, chosen.lineSpacing)) {
                    ForEach(buffer.members) { member in
                        MemberRow(
                            member: member,
                            isOwn: ownNick.map(member.isKnown(as:)) ?? false,
                            font: chosen.chatSwiftUIFont,
                            colors: colors
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A strip over the left edge, wider than the line that is drawn, to
    /// take hold of.
    private var edge: some View {
        Color.clear
            .frame(width: 7)
            .contentShape(Rectangle())
            .offset(x: -3)
            .gesture(resize)
            .onHover { inside in
                if inside { showResizeCursor() } else { hideResizeCursor() }
            }
    }

    private var resize: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                let start = widthBeforeDrag ?? clamped(width)
                widthBeforeDrag = start
                // To the left makes it wider.
                width = clamped(start - drag.translation.width)
            }
            .onEnded { _ in widthBeforeDrag = nil }
    }

    private func clamped(_ value: Double) -> Double {
        min(max(value, Self.widths.lowerBound), Self.widths.upperBound)
    }

    private func showResizeCursor() {
        guard !resizeCursorShown else { return }
        resizeCursorShown = true
        NSCursor.resizeLeftRight.push()
    }

    private func hideResizeCursor() {
        guard resizeCursorShown else { return }
        resizeCursorShown = false
        NSCursor.pop()
    }
}

/// One person: the symbol of their rank in a column of its own, so that
/// the nicknames line up, then the nickname.
private struct MemberRow: View {
    let member: Member
    /// Whether this is us.
    let isOwn: Bool
    let font: Font
    let colors: ThemeColors

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(member.rank)
                .font(font.weight(.semibold))
                .foregroundStyle(colors.accent ?? Color.accentColor)
                .frame(width: 12, alignment: .center)
            Text(member.nick)
                .font(isOwn ? font.weight(.semibold) : font)
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The whole of a nickname that is cut short, and every rank held.
        .help(member.prefixes + member.nick)
        .accessibilityElement(children: .combine)
    }
}
