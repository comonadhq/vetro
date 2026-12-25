import SwiftUI

private let pageSpace = "messages.page"

extension View {
    func messagesAtTheBottom() -> some View {
        modifier(MessagesInPage())
    }

    func messagesAtTheBottom(of store: WorkspaceStore, isCovered: Bool) -> some View {
        modifier(MessagesAtTheBottom(
            store: store,
            place: .workspace(isCovered: isCovered, showsGuide: false)
        ))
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
    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?

    func body(content: Content) -> some View {
        content.modifier(MessagesAtTheBottom(store: store, place: .page))
    }
}

private struct MessagesAtTheBottom: ViewModifier {
    let store: WorkspaceStore?
    let place: MessagePlace

    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        let messages = store?.messages(in: place) ?? []
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let store, !messages.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(messages) { message in
                            WorkspaceMessageView(store: store, kind: message.id.kind, closesPage: place == .page)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(pageSpace)) } action: { frame = $0 }
                    .onDisappear { frame = nil }
                }
            }
            .overlay { TouchRestView(content: messages.map(\.id), frame: messages.isEmpty ? nil : frame) }
            .coordinateSpace(name: pageSpace)
    }
}
