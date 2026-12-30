import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// Menu items for some commands, all for the same page.
struct CommandItems: View {
    let desk: CommandDesk
    let kinds: [CommandKind]
    let place: Workspace.Place?
    var person: String?

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        ForEach(kinds, id: \.self) { kind in
            Button(title(of: kind)) { desk.give(kind, at: place, person: person) }
                .disabled(!desk.canGive(kind, at: place))
        }
    }

    /// The dots say that something is asked first.
    private func title(of kind: CommandKind) -> String {
        settings.strings(kind.title)
            + (desk.asks(kind, at: place, person: person) ? "…" : "")
    }
}

extension CommandKind {
    /// What can be done with people, whichever page is being read.
    static let forPeople: [CommandKind] = [.query, .message, .notice, .whois]
    /// What can be done with a channel.
    static let forChannels: [CommandKind] = [.topic, .invite, .kick, .mode, .part]
    /// What concerns the server and ourselves on it.
    static let forServers: [CommandKind] = [.join, .nick, .away, .back, .raw, .quit]

    /// What the command is called in menus and on its form.
    var title: TextKey {
        switch self {
        case .action: .commandAction
        case .message: .commandMessage
        case .query: .commandQuery
        case .notice: .commandNotice
        case .whois: .commandWhois
        case .topic: .commandTopic
        case .invite: .commandInvite
        case .kick: .commandKick
        case .mode: .commandMode
        case .part: .commandPart
        case .join: .commandJoin
        case .nick: .commandNick
        case .away: .commandAway
        case .back: .commandBack
        case .quit: .commandQuit
        case .raw: .commandRaw
        }
    }

    /// What is worth knowing before giving it.
    var note: TextKey? {
        switch self {
        case .message: .commandMessageNote
        case .topic: .commandTopicNote
        case .mode: .commandModeNote
        case .part: .commandPartNote
        case .join: .commandJoinNote
        case .whois: .commandWhoisNote
        case .raw: .commandRawNote
        default: nil
        }
    }
}

extension CommandForm.Field {
    var label: TextKey {
        switch self {
        case .recipient: .fieldRecipient
        case .person: .fieldPerson
        case .channel: .fieldChannel
        case .modeTarget: .fieldModeTarget
        case .newNick: .fieldNewNick
        case .text, .firstWords: .fieldText
        case .topic: .fieldTopic
        case .awayReason, .reason: .fieldReason
        case .modes: .fieldModes
        case .line: .fieldLine
        case .key: .fieldKey
        }
    }

    /// An example of what goes there, where the label does not say enough.
    var example: String? {
        switch self {
        case .modes: "+o nickname"
        case .line: "LUSERS"
        case .channel: "#channel"
        default: nil
        }
    }
}

extension RankChange {
    var title: TextKey {
        switch self {
        case .giveOperator: .rankGiveOperator
        case .takeOperator: .rankTakeOperator
        case .giveVoice: .rankGiveVoice
        case .takeVoice: .rankTakeVoice
        }
    }
}

/// The form of one command.
struct CommandSheet: View {
    /// Gives the command. Returns `false` when its text is too long.
    let perform: (Outgoing) -> Bool

    @State private var form: CommandForm
    @State private var tooLong = false
    @FocusState private var focused: CommandForm.Field?

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsModel.self) private var settings

    init(form: CommandForm, perform: @escaping (Outgoing) -> Bool) {
        self.perform = perform
        _form = State(initialValue: form)
    }

    var body: some View {
        let strings = settings.strings
        VStack(alignment: .leading, spacing: 12) {
            Text(strings(form.kind.title))
                .font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(form.kind.fields, id: \.self) { field in
                    GridRow {
                        Text(strings(field.label))
                            .gridColumnAlignment(.trailing)
                        TextField(
                            strings(field.label),
                            text: $form[field],
                            prompt: prompt(for: field, strings: strings)
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($focused, equals: field)
                        .onSubmit(submit)
                    }
                }
            }
            if let note = form.kind.note {
                Text(strings(note))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if tooLong {
                Text(strings(.commandTooLong))
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(strings(.cancel), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(strings(.commandRun), action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.outgoing == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            // The first thing that is still to be filled in.
            focused = form.kind.fields.first { form[$0].isEmpty } ?? form.kind.fields.last
        }
    }

    private func prompt(for field: CommandForm.Field, strings: Strings) -> Text? {
        if let example = field.example { return Text(verbatim: example) }
        return field.isOptional ? Text(strings(.optional)) : nil
    }

    private func submit() {
        guard let outgoing = form.outgoing else { return }
        if perform(outgoing) { dismiss() } else { tooLong = true }
    }
}

/// The commands in the menu bar.
public struct SquircleCommands: Commands {
    private let desk: CommandDesk
    private let settings: SettingsModel

    public init(desk: CommandDesk, settings: SettingsModel) {
        self.desk = desk
        self.settings = settings
    }

    public var body: some Commands {
        CommandMenu(settings.strings(.menuServer)) {
            MenuBarItems(desk: desk, part: .server).environment(settings)
        }
        CommandMenu(settings.strings(.menuChannel)) {
            MenuBarItems(desk: desk, part: .channel).environment(settings)
        }
        CommandMenu(settings.strings(.menuPeople)) {
            MenuBarItems(desk: desk, part: .people).environment(settings)
        }
    }
}

/// The items of one menu, for the page on screen.
private struct MenuBarItems: View {
    enum Part {
        case server, channel, people
    }

    let desk: CommandDesk
    let part: Part

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        let place = desk.workspace.selection
        switch part {
        case .server:
            if let id = place?.server, let session = desk.workspace.sessions[id] {
                if session.isActive {
                    Button(settings.strings(.disconnect)) { desk.workspace.disconnect(id) }
                } else {
                    Button(settings.strings(.connect)) { desk.workspace.connect(id) }
                }
                Divider()
            }
            CommandItems(desk: desk, kinds: CommandKind.forServers, place: place)
        case .channel:
            CommandItems(desk: desk, kinds: CommandKind.forChannels, place: place)
        case .people:
            CommandItems(desk: desk, kinds: CommandKind.forPeople + [.action], place: place)
        }
    }
}
