import Foundation
import Observation

/// What was said lately on all pages of all servers, in the order it
/// arrived: the newest last.
///
/// It holds a copy of each line with where it was said, so that it can be
/// shown without walking through every page.
@MainActor
@Observable
public final class ActivityFeed {
    /// One thing that was said.
    public struct Entry: Identifiable, Equatable, Sendable {
        /// Unique within one feed, in the order the entries were added.
        public let id: Int
        /// The page it was said on.
        public let place: Workspace.Place
        /// That page's name as it was shown then.
        public let bufferName: String
        /// The line as the page shows it.
        public let text: String
        /// When it was said.
        public let time: Date
    }

    public private(set) var entries: [Entry] = []

    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var nextID = 0

    /// - Parameter limit: How many entries are kept; older ones are
    ///   dropped. The pages themselves keep their lines.
    public init(limit: Int = 500) {
        self.limit = max(1, limit)
    }

    public func add(place: Workspace.Place, bufferName: String, text: String, time: Date) {
        entries.append(Entry(
            id: nextID, place: place, bufferName: bufferName, text: text, time: time
        ))
        nextID += 1
        let excess = entries.count - limit
        if excess > 0 {
            entries.removeFirst(excess)
        }
    }

    /// Forgets what was said on one server.
    public func remove(server: UUID) {
        entries.removeAll { $0.place.server == server }
    }

    /// Forgets everything. The pages keep their lines.
    public func clear() {
        entries.removeAll()
    }
}
