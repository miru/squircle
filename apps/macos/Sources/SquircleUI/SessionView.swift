import SquircleSession
import SquircleSettings
import SwiftUI

/// A connection: its pages listed on the left, the chosen one on the right.
struct SessionView: View {
    let model: ConnectionModel

    /// What is being typed on each page. Kept apart so that words meant
    /// for one channel are not sent to another after switching pages.
    @State private var unsent: [BufferID: String] = [:]

    @Environment(SettingsModel.self) private var settings

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                ForEach(model.buffers) { buffer in
                    BufferRow(buffer: buffer)
                        .tag(buffer.id)
                }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 320)
        } detail: {
            BufferView(model: model, buffer: model.selected, input: input)
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(settings.strings(.disconnect)) { model.disconnect() }
            }
        }
    }

    /// The list wants something it can clear; the model always has a page
    /// selected, so clearing is ignored.
    private var selection: Binding<BufferID?> {
        Binding(
            get: { model.selectedID },
            set: { id in
                if let id { model.select(id) }
            }
        )
    }

    private var input: Binding<String> {
        let page = model.selectedID
        return Binding(
            get: { unsent[page] ?? "" },
            set: { unsent[page] = $0.isEmpty ? nil : $0 }
        )
    }

    private var title: String {
        switch model.phase {
        case .registered(let nick): "\(model.selected.name) (\(nick))"
        case .connecting: settings.strings(.connecting)
        case .idle, .disconnected: "Squircle"
        }
    }
}

/// One page in the list.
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
