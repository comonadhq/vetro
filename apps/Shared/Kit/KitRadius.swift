import CoreGraphics

enum KitRadius {
    #if os(macOS)
        static let outer: CGFloat = 12
        static let inner: CGFloat = 8
        static let small: CGFloat = 5
    #else
        static let outer: CGFloat = 26
        static let tile: CGFloat = 18
        static let inner: CGFloat = 12
        static let small: CGFloat = 8
    #endif
    static let panel: CGFloat = 23
}
