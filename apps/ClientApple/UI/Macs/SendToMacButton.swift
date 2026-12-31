import SwiftUI
import UIKit

struct SendToMacButton: View {
    private static let staysHere: Set<UIActivity.ActivityType> = [
        .print, .copyToPasteboard, .saveToCameraRoll, .assignToContact, .markupAsPDF,
        UIActivity.ActivityType("com.apple.DocumentManagerUICore.SaveToFiles")
    ]

    static func leavesThisDevice(_ activity: UIActivity.ActivityType?) -> Bool {
        activity.map { !staysHere.contains($0) } ?? false
    }

    let address: String
    let onEnd: (Bool) -> Void

    @State private var isSharing = false

    var body: some View {
        if let url = URL(string: "https://\(address)") {
            Button {
                isSharing = true
            } label: {
                Label("Send to Mac", systemImage: "square.and.arrow.up")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(KitPalette.standard.textAction.color)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        KitTint.blue.color.opacity(0.14),
                        in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
                    )
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .background(ShareSheetAnchor(url: url, isSharing: $isSharing, onEnd: onEnd))
            .accessibilityIdentifier("lobby.sendToMac")
        }
    }
}

private struct ShareSheetAnchor: UIViewControllerRepresentable {
    let url: URL
    @Binding var isSharing: Bool
    let onEnd: (Bool) -> Void

    func makeUIViewController(context _: Context) -> ShareSheetController {
        ShareSheetController()
    }

    func updateUIViewController(_ controller: ShareSheetController, context _: Context) {
        guard isSharing else {
            return
        }
        controller.share(url) { isSent in
            isSharing = false
            onEnd(isSent)
        }
    }
}

private final class ShareSheetController: UIViewController {
    private var isOpen = false

    func share(_ url: URL, onEnd: @escaping (Bool) -> Void) {
        guard !isOpen else {
            return
        }
        isOpen = true
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.completionWithItemsHandler = { [weak self] activity, isDone, _, _ in
            self?.isOpen = false
            onEnd(isDone && SendToMacButton.leavesThisDevice(activity))
        }
        Task {
            present(sheet, animated: true)
        }
    }
}
