import SwiftUI

private let pageSpace = "messages.page"
private let messageShoulder: CGFloat = 28

extension View {
    func messagesAtTheBottom(
        sideInset: CGFloat = KitMetrics.rowInset,
        onHeight: @escaping (CGFloat) -> Void = { _ in }
    ) -> some View {
        modifier(MessagesInPage(sideInset: sideInset, onHeight: onHeight))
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
                WorkspaceMessageView(store: store, kind: message.id.kind, values: store.messageValues)
                    .padding(.bottom, edge == .bottom ? inset : 0)
            }
        }
    }
}

private struct MessagesInPage: ViewModifier {
    let sideInset: CGFloat
    let onHeight: (CGFloat) -> Void

    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?

    func body(content: Content) -> some View {
        content.modifier(MessagesAtTheBottom(store: store, place: .page, sideInset: sideInset, onHeight: onHeight))
    }
}

private struct MessagesAtTheBottom: ViewModifier {
    let store: WorkspaceStore?
    let place: MessagePlace
    var sideInset: CGFloat = 12
    var onHeight: (CGFloat) -> Void = { _ in }

    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        let messages = store?.messages(in: place) ?? []
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let store, !messages.isEmpty {
                    let values = store.messageValues
                    VStack(spacing: 0) {
                        ForEach(messages) { message in
                            WorkspaceMessageView(
                                store: store,
                                kind: message.id.kind,
                                values: values,
                                closesPage: place == .page,
                                sideInset: sideInset
                            )
                        }
                    }
                    .background {
                        if place == .page {
                            KitBottomEdge(fades: false)
                                .padding(.top, messageShoulder)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(pageSpace)) } action: { frame = $0 }
                    .onGeometryChange(for: CGFloat.self, of: \.size.height, action: onHeight)
                    .onDisappear {
                        frame = nil
                        onHeight(0)
                    }
                }
            }
            .overlay { TouchRestView(content: messages.map(\.id), frame: messages.isEmpty ? nil : frame) }
            .coordinateSpace(name: pageSpace)
    }
}
