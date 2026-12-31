import SquircleServers
import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// The saved servers, each followed by the pages of its connection.
struct Sidebar: View {
    let workspace: Workspace
    let desk: CommandDesk
    /// Opens the form for a saved server, or for a new one.
    let edit: (ServerProfile?) -> Void
    /// Asks whether to delete a server.
    let delete: (ServerProfile) -> Void

    /// The server a channel is being added to, while its form is open.
    @State private var addingChannel: ServerProfile?
    /// Why the saved channels could not be changed, when they could not.
    @State private var channelProblem: String?

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        List(selection: selection) {
            ForEach(workspace.servers.profiles) { profile in
                Section {
                    ServerRow(
                        profile: profile,
                        session: workspace.sessions[profile.id],
                        addChannelHelp: settings.strings(.addChannel),
                        addChannel: { addingChannel = profile }
                    )
                    .tag(Workspace.Place(server: profile.id))
                    .contextMenu { menu(for: profile) }
                    if let session = workspace.sessions[profile.id] {
                        ForEach(session.buffers.dropFirst()) { buffer in
                            let place = Workspace.Place(server: profile.id, buffer: buffer.id)
                            BufferRow(buffer: buffer)
                                .tag(place)
                                .contextMenu { menu(for: buffer, at: place) }
                        }
                    }
                }
            }
        }
        .sheet(item: $addingChannel) { profile in
            ChannelAdder(serverName: profile.displayName) { name in
                changeChannels { _ = try workspace.addChannel(name, to: profile.id) }
            }
            .environment(settings)
        }
        .alert(
            channelProblem ?? "",
            isPresented: Binding(
                get: { channelProblem != nil },
                set: { shown in
                    if !shown { channelProblem = nil }
                }
            )
        ) {
            Button("OK") {}
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if let problem = workspace.servers.problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Button {
                    edit(nil)
                } label: {
                    Label(settings.strings(.addServer), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    /// The list wants something it can clear; clearing is ignored, so that
    /// a click on empty space does not hide the page being read.
    private var selection: Binding<Workspace.Place?> {
        Binding(
            get: { workspace.selection },
            set: { place in
                if let place { workspace.select(place) }
            }
        )
    }

    @ViewBuilder
    private func menu(for profile: ServerProfile) -> some View {
        let strings = settings.strings
        if workspace.sessions[profile.id]?.isActive == true {
            Button(strings(.disconnect)) { workspace.disconnect(profile.id) }
        } else {
            Button(strings(.connect)) { workspace.connect(profile.id) }
        }
        Button(strings(.addChannel)) { addingChannel = profile }
        Divider()
        CommandItems(
            desk: desk, kinds: CommandKind.forServers, place: Workspace.Place(server: profile.id)
        )
        Divider()
        Button(strings(.editServer)) { edit(profile) }
        Button(strings(.deleteServer), role: .destructive) { delete(profile) }
    }

    /// What can be done with a channel or a conversation in the list.
    @ViewBuilder
    private func menu(for buffer: Buffer, at place: Workspace.Place) -> some View {
        let strings = settings.strings
        CommandItems(
            desk: desk,
            kinds: buffer.kind == .channel ? CommandKind.forChannels : [.whois, .notice],
            place: place
        )
        Divider()
        Button(strings(buffer.kind == .channel ? .leaveChannel : .closeConversation)) {
            changeChannels { try workspace.removePage(place) }
        }
    }

    /// Adds or removes a channel. What is on screen changes even when the
    /// server's saved channels could not be changed to match; that is said.
    private func changeChannels(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            channelProblem = settings.strings.channelNotSaved(reason: String(describing: error))
        }
    }
}

/// A saved server in the list. Selecting it shows the server's own page.
private struct ServerRow: View {
    let profile: ServerProfile
    let session: ConnectionModel?
    /// What the button that adds a channel is called.
    let addChannelHelp: String
    let addChannel: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Label {
                Text(DisplayText.safeName(profile.displayName)).fontWeight(.semibold)
            } icon: {
                Image(systemName: "server.rack")
            }
            // A server that is not connected is shown fainter.
            .foregroundStyle(session?.isActive == true ? Color.primary : Color.secondary)
            Spacer(minLength: 0)
            Button(action: addChannel) {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help(addChannelHelp)
            .accessibilityLabel(addChannelHelp)
        }
    }
}

/// One page of a connection in the list.
private struct BufferRow: View {
    let buffer: Buffer

    var body: some View {
        Label(DisplayText.safeName(buffer.name), systemImage: icon)
            .foregroundStyle(dimmed ? Color.secondary : Color.primary)
            .badge(buffer.unread)
    }

    private var icon: String {
        switch buffer.kind {
        case .server: "server.rack"
        case .channel: "number"
        case .query: "person"
        }
    }

    /// A channel we are not in (any more) is shown fainter.
    private var dimmed: Bool {
        buffer.kind == .channel && !buffer.isJoined
    }
}
