import Foundation
import Observation
import SquircleSession

/// Where commands given by menus and buttons come together: it opens the
/// form of those that need filling in, and gives the others at once.
@MainActor
@Observable
public final class CommandDesk {
    /// A form that is open, and the page it was opened for.
    public struct Request: Identifiable {
        public let id = UUID()
        public let place: Workspace.Place
        public let form: CommandForm
    }

    public var request: Request?
    @ObservationIgnored public let workspace: Workspace

    public init(workspace: Workspace) {
        self.workspace = workspace
    }

    /// Whether a command can be given on this server now.
    public func canGive(_ kind: CommandKind, at place: Workspace.Place?) -> Bool {
        guard let place, let session = workspace.sessions[place.server] else { return false }
        // Leaving works while the connection is still on its way, too.
        if kind == .quit { return session.isActive }
        guard session.ownNick != nil else { return false }
        return kind != .action || place.buffer != .server
    }

    /// Whether giving a command here opens its form first. It does not
    /// where there is nothing left to fill in.
    public func asks(_ kind: CommandKind, at place: Workspace.Place?, person: String? = nil) -> Bool {
        switch kind {
        case .query:
            return person == nil
        case .whois:
            guard person == nil, let place else { return false }
            let page = workspace.sessions[place.server]?.buffers.first { $0.id == place.buffer }
            return page?.kind != .query
        default:
            return !kind.fields.isEmpty
        }
    }

    /// Opens the form of a command, or gives it when it needs none.
    ///
    /// - Parameter person: Whom it is about, when it was chosen on
    ///   somebody in a list.
    public func give(_ kind: CommandKind, at place: Workspace.Place?, person: String? = nil) {
        guard let place, canGive(kind, at: place),
              let session = workspace.sessions[place.server],
              let page = session.buffers.first(where: { $0.id == place.buffer })
        else { return }
        var form = CommandForm(
            kind, page: page.kind == .server ? "" : page.name, person: person
        )
        if kind == .nick { form[.newNick] = session.ownNick ?? "" }
        // On a conversation's own page, it is about one with somebody else.
        if kind == .query, person == nil { form[.person] = "" }
        if kind == .topic { form[.topic] = page.topic ?? "" }
        if !asks(kind, at: place, person: person), let outgoing = form.outgoing {
            _ = perform(outgoing, kind: kind, at: place)
        } else {
            request = Request(place: place, form: form)
        }
    }

    /// Gives a rank to somebody in a channel, or takes it.
    public func change(_ rank: RankChange, of nick: String, at place: Workspace.Place) {
        guard let session = workspace.sessions[place.server],
              let page = session.buffers.first(where: { $0.id == place.buffer }),
              let outgoing = rank.outgoing(channel: page.name, nick: nick)
        else { return }
        session.perform(outgoing, on: page.id)
    }

    /// Returns `false` when it was not sent because the text is too long.
    public func perform(_ outgoing: Outgoing, kind: CommandKind, at place: Workspace.Place) -> Bool {
        guard let session = workspace.sessions[place.server] else { return true }
        let sent = session.perform(outgoing, on: place.buffer)
        // The answer comes on the server's page.
        if sent, kind == .whois || kind == .raw {
            workspace.select(Workspace.Place(server: place.server))
        }
        return sent
    }
}
