import SquircleServers
import SquircleSession
import SquircleSettings
import SquircleWorkspace
import SwiftUI

/// The window's content: the saved servers and their pages on the left,
/// the chosen page on the right with who is in the channel beside it,
/// and below them what is said elsewhere.
public struct RootView: View {
    private let workspace: Workspace
    private let desk: CommandDesk

    /// The server being added or changed, while its form is open.
    @State private var editing: ServerEditing?
    /// The server the user is asked to confirm deleting.
    @State private var deleting: ServerProfile?
    /// What is being typed on each page. Kept apart so that words meant
    /// for one channel are not sent to another after switching pages.
    @State private var unsent: [Workspace.Place: String] = [:]
    /// What was sent from each page, to go back to with the arrow keys.
    @State private var histories: [Workspace.Place: InputHistory] = [:]
    /// Something that went wrong outside any connection.
    @State private var problem: String?

    /// Whether the list of who is in the channel is shown. Kept between
    /// starts of the app.
    @AppStorage(MemberPane.shownKey) private var membersShown = true

    @Environment(SettingsModel.self) private var settings

    public init(desk: CommandDesk) {
        workspace = desk.workspace
        self.desk = desk
    }

    public var body: some View {
        let strings = settings.strings
        NavigationSplitView {
            Sidebar(workspace: workspace, desk: desk, edit: edit, delete: { deleting = $0 })
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 340)
        } detail: {
            detail
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // Only a channel has people in it.
                if workspace.selectedSession?.selected.kind == .channel {
                    Button {
                        membersShown.toggle()
                    } label: {
                        Label(
                            strings(membersShown ? .membersHide : .membersShow),
                            systemImage: "person.2"
                        )
                    }
                    .help(strings(membersShown ? .membersHide : .membersShow))
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if let id = workspace.selectedServer, let session = workspace.selectedSession {
                    if session.isActive {
                        Button(strings(.disconnect)) { workspace.disconnect(id) }
                    } else {
                        Button(strings(.connect)) { workspace.connect(id) }
                    }
                }
            }
        }
        .sheet(item: $editing) { request in
            ServerEditor(
                draft: request.draft,
                hasSavedPassword: request.hasSavedPassword,
                save: save
            )
            .environment(settings)
        }
        .sheet(item: Binding(get: { desk.request }, set: { desk.request = $0 })) { request in
            CommandSheet(form: request.form) { outgoing in
                desk.perform(outgoing, kind: request.form.kind, at: request.place)
            }
            .environment(settings)
        }
        .confirmationDialog(
            strings.deleteConfirmation(name: deleting?.displayName ?? ""),
            isPresented: Binding(
                get: { deleting != nil },
                set: { shown in
                    if !shown { deleting = nil }
                }
            ),
            presenting: deleting
        ) { profile in
            Button(strings(.delete), role: .destructive) { remove(profile) }
            Button(strings(.cancel), role: .cancel) {}
        } message: { _ in
            Text(strings(.deleteServerNote))
        }
        .environment(\.openURL, OpenURLAction { url in
            // Links are only made for these, but this is where it counts.
            Links.mayOpen(url) ? .systemAction : .discarded
        })
        .alert(
            strings.passwordWithoutTlsQuestion(
                name: workspace.passwordQuestions.first
                    .flatMap { workspace.servers.profile($0)?.displayName } ?? ""
            ),
            isPresented: Binding(
                get: { !workspace.passwordQuestions.isEmpty },
                set: { _ in }
            ),
            presenting: workspace.passwordQuestions.first
        ) { id in
            Button(strings(.sendPasswordAnyway), role: .destructive) {
                answerPasswordQuestion(for: id, send: true)
            }
            Button(strings(.doNotConnect), role: .cancel) {
                answerPasswordQuestion(for: id, send: false)
            }
        } message: { _ in
            Text(strings(.passwordWithoutTlsNote))
        }
        .alert(
            strings.passwordWithoutTlsQuestion(
                name: workspace.typedPasswordQuestion
                    .flatMap { workspace.servers.profile($0)?.displayName } ?? ""
            ),
            isPresented: Binding(
                get: { workspace.typedPasswordQuestion != nil },
                set: { _ in }
            ),
            presenting: workspace.typedPasswordQuestion
        ) { id in
            Button(strings(.sendPasswordAnyway), role: .destructive) {
                workspace.sessions[id]?.answerTypedPassword(send: true)
            }
            Button(strings(.doNotSend), role: .cancel) {
                workspace.sessions[id]?.answerTypedPassword(send: false)
            }
        } message: { _ in
            Text(strings(.typedPasswordNote))
        }
        .alert(
            problem ?? "",
            isPresented: Binding(
                get: { problem != nil },
                set: { shown in
                    if !shown { problem = nil }
                }
            )
        ) {
            Button("OK") {}
        }
        .task { workspace.start() }
        .frame(minWidth: 680, minHeight: 420)
    }

    @ViewBuilder private var detail: some View {
        let strings = settings.strings
        if let place = workspace.selection, let session = workspace.sessions[place.server] {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    BufferView(
                        model: session, buffer: session.selected, desk: desk, place: place,
                        input: input(at: place),
                        history: Binding(
                            get: { histories[place] ?? InputHistory() },
                            set: { histories[place] = $0 }
                        )
                    )
                        // A page of its own each time: its scroll position and
                        // the keyboard focus start afresh.
                        .id(place)
                        .frame(minWidth: 220)
                    if membersShown, session.selected.kind == .channel {
                        MemberPane(
                            buffer: session.selected, isOwn: session.isOurs,
                            desk: desk, place: place
                        )
                    }
                }
                .frame(minHeight: 140)
                // Asked first how tall it wants to be; the page takes the rest.
                ActivityPane(workspace: workspace)
                    .layoutPriority(1)
            }
        } else if workspace.servers.profiles.isEmpty {
            ContentUnavailableView {
                Label(strings(.noServers), systemImage: "server.rack")
            } description: {
                Text(strings(.noServersNote))
            } actions: {
                Button(strings(.addServer)) { edit(nil) }
            }
        } else {
            ContentUnavailableView(strings(.chooseServer), systemImage: "sidebar.left")
        }
    }

    private func input(at place: Workspace.Place) -> Binding<String> {
        Binding(
            get: { unsent[place] ?? "" },
            set: { unsent[place] = $0.isEmpty ? nil : $0 }
        )
    }

    private var title: String {
        guard let profile = workspace.selectedProfile, let session = workspace.selectedSession else {
            return "Squircle"
        }
        let page = session.selected
        let serverName = DisplayText.safeName(profile.displayName)
        let name = page.kind == .server ? serverName : "\(DisplayText.safeName(page.name)) (\(serverName))"
        switch session.phase {
        case .registered(let nick): return "\(name): \(DisplayText.safeName(nick))"
        case .connecting: return "\(name): \(settings.strings(.connecting))"
        case .waitingToReconnect: return "\(name): \(settings.strings(.waitingToReconnect))"
        case .idle, .disconnected: return "\(name): \(settings.strings(.notConnected))"
        }
    }

    /// Opens the form for a new server, or for a saved one.
    private func edit(_ profile: ServerProfile?) {
        if let profile {
            editing = ServerEditing(
                draft: ServerDraft(editing: profile),
                hasSavedPassword: workspace.servers.hasPassword(profile.id)
            )
        } else {
            editing = ServerEditing(draft: ServerDraft(), hasSavedPassword: false)
        }
    }

    /// Saves what the form holds. Returns what went wrong, or `nil` when
    /// all of it was saved.
    private func save(_ draft: ServerDraft) -> String? {
        guard let profile = draft.profile() else { return nil }
        do {
            try workspace.save(profile, password: draft.passwordChange)
            return nil
        } catch {
            let reason = String(describing: error)
            var asSaved = workspace.servers.profile(profile.id)
            // Not part of the form.
            asSaved?.allowsUnencryptedLogin = profile.allowsUnencryptedLogin
            let serverSaved = asSaved == profile
            return serverSaved
                ? settings.strings.passwordNotSaved(reason: reason)
                : settings.strings.notSaved(reason: reason)
        }
    }

    private func answerPasswordQuestion(for id: UUID, send: Bool) {
        do {
            try workspace.answerPasswordQuestion(for: id, send: send)
        } catch {
            problem = settings.strings.notSaved(reason: String(describing: error))
        }
    }

    private func remove(_ profile: ServerProfile) {
        do {
            try workspace.remove(profile.id)
            unsent = unsent.filter { $0.key.server != profile.id }
            histories = histories.filter { $0.key.server != profile.id }
        } catch {
            problem = String(describing: error)
        }
    }
}

/// A form to open: the draft to start from.
struct ServerEditing: Identifiable {
    let id = UUID()
    let draft: ServerDraft
    let hasSavedPassword: Bool
}
