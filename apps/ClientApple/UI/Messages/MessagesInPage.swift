import SwiftUI

extension View {
    func messagesAtTheBottom() -> some View {
        modifier(MessagesInPage())
    }

    func approvalsAtTheEdge(_ edge: VerticalEdge, of store: WorkspaceStore?, inset: CGFloat) -> some View {
        safeAreaInset(edge: edge, spacing: 0) {
            if let store, let message = store.messages(in: .panel).first {
                WorkspaceMessageView(store: store, kind: message.id.kind)
                    .padding(.bottom, edge == .bottom ? inset : 0)
            }
        }
    }
}

private struct MessagesInPage: ViewModifier {
    private static let space = "messages.page"

    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        let messages = store?.messages(in: .page) ?? []
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let store, !messages.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(messages) { WorkspaceMessageView(store: store, kind: $0.id.kind, closesPage: true) }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame = $0 }
                    .onDisappear { frame = nil }
                }
            }
            .overlay { TouchRestView(content: messages.map(\.id), frame: messages.isEmpty ? nil : frame) }
            .coordinateSpace(name: Self.space)
    }
}
