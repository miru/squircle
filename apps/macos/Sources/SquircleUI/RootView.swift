import SquircleSession
import SwiftUI

/// The window's content: the form to connect, then the conversation.
public struct RootView: View {
    private let model: ConnectionModel

    @State private var draft = ConnectionDraft()

    public init(model: ConnectionModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            switch model.phase {
            case .idle:
                ConnectView(model: model, notice: nil, draft: $draft)
            case .disconnected(let reason):
                ConnectView(model: model, notice: reason, draft: $draft)
            case .connecting, .registered:
                SessionView(model: model)
            }
        }
        .frame(minWidth: 640, minHeight: 400)
    }
}
