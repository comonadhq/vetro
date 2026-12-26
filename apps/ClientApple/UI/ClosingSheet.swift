import SwiftUI
import UIKit

extension View {
    func closingSheet<Item: Identifiable>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> some View
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { shown in
            content(shown).background(UnwantedPageCloser { item.wrappedValue != nil })
        }
    }

    func closingSheet(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().background(UnwantedPageCloser { isPresented.wrappedValue })
        }
    }
}

private struct UnwantedPageCloser: UIViewControllerRepresentable {
    let isWanted: @MainActor () -> Bool

    func makeUIViewController(context _: Context) -> UnwantedPageController {
        UnwantedPageController(isWanted: isWanted)
    }

    func updateUIViewController(_ controller: UnwantedPageController, context _: Context) {
        controller.isWanted = isWanted
    }
}

private final class UnwantedPageController: UIViewController {
    var isWanted: @MainActor () -> Bool

    init(isWanted: @escaping @MainActor () -> Bool) {
        self.isWanted = isWanted
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isWanted() {
            presentingViewController?.dismiss(animated: false)
        }
    }
}
