#if DEBUG
    import SwiftUI

    struct MadeOnce<Content: View>: View {
        let make: @MainActor () -> Content
        @State private var content: Content?

        init(_ make: @escaping @MainActor () -> Content) {
            self.make = make
        }

        var body: some View {
            if let content {
                content
            } else {
                Color.clear.onAppear { content = make() }
            }
        }
    }
#endif
