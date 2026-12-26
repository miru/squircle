import SquircleServers
import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// The saved servers, each followed by the pages of its connection.
struct Sidebar: View {
    let workspace: Workspace
    /// Opens the form for a saved server, or for a new one.
    let edit: (ServerProfile?) -> Void
    /// Asks whether to delete a server.
    let delete: (ServerProfile) -> Void

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        List(selection: selection) {
            ForEach(workspace.servers.profiles) { profile in
                Section {
                    ServerRow(profile: profile, session: workspace.sessions[profile.id])
                        .tag(Workspace.Place(server: profile.id))
                        .contextMenu { menu(for: profile) }
                    if let session = workspace.sessions[profile.id] {
                        ForEach(session.buffers.dropFirst()) { buffer in
                            BufferRow(buffer: buffer)
                                .tag(Workspace.Place(server: profile.id, buffer: buffer.id))
                        }
                    }
                }
            }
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
        Divider()
        Button(strings(.editServer)) { edit(profile) }
        Button(strings(.deleteServer), role: .destructive) { delete(profile) }
    }
}

/// A saved server in the list. Selecting it shows the server's own page.
private struct ServerRow: View {
    let profile: ServerProfile
    let session: ConnectionModel?

    var body: some View {
        Label {
            Text(profile.displayName).fontWeight(.semibold)
        } icon: {
            Image(systemName: "server.rack")
        }
        // A server that is not connected is shown fainter.
        .foregroundStyle(session?.isActive == true ? Color.primary : Color.secondary)
    }
}

/// One page of a connection in the list.
private struct BufferRow: View {
    let buffer: Buffer

    var body: some View {
        Label(buffer.name, systemImage: icon)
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
