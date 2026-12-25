import SwiftUI
import UIKit

struct PhoneKeyboardObserverModifier: ViewModifier {
    let onCover: @MainActor (_ height: CGFloat, _ isLandscape: Bool) -> Void
    let onHide: @MainActor (_ isFloating: Bool, _ isLandscape: Bool) -> Void

    @State private var window: UIWindow?
    @State private var hiding: Task<Void, Never>?
    private static let settleTime: Duration = .milliseconds(300)
    private static let lowestKeyboard: CGFloat = 100

    func body(content: Content) -> some View {
        content
            .background(WindowReader(window: $window))
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) {
                report($0)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                hide()
            }
    }

    private func report(_ notification: Notification) {
        guard let window, let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let keyboard = window.convert(end, from: window.screen.coordinateSpace)
        if let height = Self.coveredHeight(of: keyboard, in: window.bounds) {
            hiding?.cancel()
            onCover(height, window.bounds.size.isLandscape)
        } else {
            hide()
        }
    }

    private func hide() {
        guard let window else {
            return
        }
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: Self.settleTime)
            if !Task.isCancelled {
                onHide(
                    Self.isOnScreen(window.keyboardLayoutGuide.layoutFrame),
                    window.bounds.size.isLandscape
                )
            }
        }
    }

    static func isOnScreen(_ guide: CGRect) -> Bool {
        guide.height > lowestKeyboard
    }

    static func coveredHeight(of keyboard: CGRect, in window: CGRect) -> CGFloat? {
        guard keyboard.minY < window.maxY, !keyboard.isEmpty else {
            return nil
        }
        let isDocked = keyboard.maxY >= window.maxY - 1 && keyboard.width >= window.width - 1
        return isDocked ? window.maxY - keyboard.minY : 0
    }
}

extension CGSize {
    var isLandscape: Bool {
        width > height
    }
}

private struct WindowReader: UIViewRepresentable {
    @Binding var window: UIWindow?

    final class Reader: UIView {
        var onWindow: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }

    func makeUIView(context _: Context) -> Reader {
        let reader = Reader()
        reader.isUserInteractionEnabled = false
        reader.onWindow = { next in
            next?.keyboardLayoutGuide.followsUndockedKeyboard = true
            Task { @MainActor in window = next }
        }
        return reader
    }

    func updateUIView(_: Reader, context _: Context) {}
}
