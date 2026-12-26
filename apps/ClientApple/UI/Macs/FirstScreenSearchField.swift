import SwiftUI

struct FirstScreenSearchField: View {
    @Binding var query: String
    let edge: VerticalEdge
    let isFocused: FocusState<Bool>.Binding

    var body: some View {
        KitSearchField(
            prompt: "Search Macs and Functions",
            identifier: "lobby.searchField",
            text: $query,
            edge: edge
        )
        .focused(isFocused)
        .submitLabel(.search)
        .onKeyPress(.escape) {
            isFocused.wrappedValue = false
            return .handled
        }
    }
}

struct FirstScreenSearchBar: ViewModifier {
    @Binding var query: String
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .bottom, spacing: 0) {
            FirstScreenSearchField(query: $query, edge: .bottom, isFocused: $isFocused)
        }
    }
}
