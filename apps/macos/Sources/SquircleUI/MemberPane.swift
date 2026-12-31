import AppKit
import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// Who is in the channel being read, in a strip to the right of it: those
/// of the highest rank first, each with the symbol of their rank.
struct MemberPane: View {
    let buffer: Buffer
    /// Whether a member is us, to tell our line from the others.
    let isOwn: (Member) -> Bool
    let desk: CommandDesk
    /// The channel's page.
    let place: Workspace.Place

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
            let operators = buffer.members.count(where: \.isOperator)
            if operators > 0 {
                // How many run the channel, with the mark they carry below.
                HStack(spacing: 3) {
                    RankBadge(symbol: "@", filled: true, size: 11, colors: colors)
                    Text(String(operators))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(colors.secondaryText)
                }
                .help(settings.strings.operators(count: operators))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(settings.strings.operators(count: operators))
            }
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
                            isOwn: isOwn(member),
                            rankName: settings.strings.rankName(member.rank),
                            font: chosen.chatSwiftUIFont,
                            fontSize: chosen.chatFontSize,
                            colors: colors
                        )
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            desk.give(.query, at: place, person: member.nick)
                        }
                        .contextMenu { menu(for: member) }
                        .accessibilityAction(named: Text(settings.strings(.commandQuery))) {
                            desk.give(.query, at: place, person: member.nick)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// What can be done with somebody in the channel.
    @ViewBuilder
    private func menu(for member: Member) -> some View {
        let strings = settings.strings
        CommandItems(
            desk: desk, kinds: CommandKind.forPeople, place: place, person: member.nick
        )
        Divider()
        Menu(strings(.rank)) {
            ForEach(RankChange.allCases, id: \.self) { change in
                Button(strings(change.title)) {
                    desk.change(change, of: member.nick, at: place)
                }
            }
        }
        CommandItems(desk: desk, kinds: [.kick], place: place, person: member.nick)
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

/// One person: the mark of their rank in a column of its own, so that
/// the nicknames line up, then the nickname.
private struct MemberRow: View {
    let member: Member
    /// Whether this is us.
    let isOwn: Bool
    /// What the rank is called, when it has a name.
    let rankName: String?
    let font: Font
    let fontSize: Double
    let colors: ThemeColors

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            RankBadge(
                symbol: DisplayText.safeName(member.rank), filled: member.isOperator, size: fontSize, colors: colors
            )
            Text(DisplayText.safeName(member.nick))
                .font(isOwn ? font.weight(.semibold) : font)
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The whole of a nickname that is cut short, and what the mark
        // beside it means.
        .help(explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(explanation)
    }

    private var explanation: String {
        let nick = DisplayText.safeName(member.nick)
        return rankName.map { "\(nick): \($0)" } ?? DisplayText.safeName(member.prefixes) + nick
    }
}

/// The mark of a rank. Those who run the channel get the symbol on a
/// filled shape, the other ranks the symbol alone, and those without a
/// rank an empty space of the same width: who is an operator shows by
/// shape and symbol, not by colour alone.
private struct RankBadge: View {
    /// The rank's symbol, such as `@`. Empty for no rank.
    let symbol: String
    /// Whether this is the mark of those who run the channel.
    let filled: Bool
    /// The size of the text beside it.
    let size: Double
    let colors: ThemeColors

    var body: some View {
        let side = (size * 1.25).rounded()
        let accent = colors.accent ?? Color.accentColor
        Text(symbol)
            .font(.system(size: size * 0.85, weight: .bold, design: .rounded))
            .foregroundStyle(filled ? onAccent : accent)
            .frame(width: side, height: side)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
                        .fill(accent)
                }
            }
            .accessibilityHidden(true)
    }

    /// The colour of a symbol that stands on the accent colour: the
    /// page's own background.
    private var onAccent: Color {
        colors.background ?? Color(nsColor: .windowBackgroundColor)
    }
}
