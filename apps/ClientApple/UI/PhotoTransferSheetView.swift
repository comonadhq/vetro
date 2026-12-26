import CoreProtocol
import PhotosUI
import SwiftUI

private let palette = KitPalette.standard

struct PhotoPickerView: UIViewControllerRepresentable {
    let onPick: ([PickedPhoto]) -> Void

    static var configuration: PHPickerConfiguration {
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .livePhotos, .videos])
        configuration.preferredAssetRepresentationMode = .current
        configuration.selection = .ordered
        configuration.selectionLimit = ClientPhotoQueue.maxItems
        return configuration
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        let picker = PHPickerViewController(configuration: Self.configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: PHPickerViewController, context _: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    @MainActor
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: ([PickedPhoto]) -> Void

        init(onPick: @escaping ([PickedPhoto]) -> Void) {
            self.onPick = onPick
        }

        func picker(_: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPick(results.map { PickedPhoto(provider: $0.itemProvider) })
        }
    }
}

struct PhotoTransferSheetView: View {
    let store: WorkspaceStore

    var body: some View {
        KitSheet(title: "Send Photos", onClose: store.closePhotos, content: {
            KitScrollPage {
                KitSection(footer: footer) {
                    ForEach(store.productivity.photos.rows) { row in
                        PhotoTransferRow(row: row)
                    }
                }
                if store.productivity.photos.isRunning {
                    KitSection {
                        KitActionRow(title: "Cancel Transfer") {
                            Task { await store.cancelPhotos() }
                        }
                        .disabled(store.productivity.photos.isCancelled)
                        .accessibilityIdentifier("photos.cancel")
                    }
                } else {
                    if store.canTryPhotosAgain {
                        KitSection {
                            if store.offersSpaceForPhotos {
                                KitActionRow(title: "Free Up Space") {
                                    Task { await store.freeUpSpaceForFiles() }
                                }
                                .accessibilityIdentifier("photos.free-up-space")
                            }
                            KitActionRow(title: "Try Again") {
                                Task { await store.tryPhotosAgain() }
                            }
                            .accessibilityIdentifier("photos.try-again")
                        }
                    }
                    KitPrimaryButton(title: "Done", action: store.closePhotos)
                        .accessibilityIdentifier("photos.done")
                }
            }
        })
        .sensoryFeedback(.success, trigger: store.productivity.photos.isRunning) { wasRunning, isRunning in
            wasRunning && !isRunning && store.productivity.photos.savedCount > 0
        }
    }

    private var footer: LocalizedStringResource {
        store.productivity.photos.isRunning
            ? "Keep Vetro open until all items are on the Mac."
            : "Photos go to Downloads on the Mac. A Live Photo arrives as a photo and a video."
    }
}

private struct PhotoTransferRow: View {
    let row: ClientPhotoQueue.Row

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 56

    var body: some View {
        HStack(spacing: KitMetrics.tileGap) {
            Image(systemName: symbol.name)
                .font(.title3)
                .foregroundStyle(symbol.tint)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? 44 : 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.name)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(row.state.text)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                if let timeText = row.state.timeText {
                    Text(timeText)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                if let fraction {
                    ProgressView(value: min(1, max(0, fraction)))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onChange(of: row.state.isFinished) { _, isFinished in
            if isFinished {
                AccessibilityNotification.Announcement("\(row.name), \(String(localized: row.state.text))").post()
            }
        }
    }

    private var fraction: Double? {
        switch row.state {
        case let .loading(fraction): fraction
        case let .sending(sending): sending.fraction
        case .waiting, .verifying, .saved, .unconfirmed, .notLoaded, .unsent, .failed: nil
        }
    }

    private var symbol: (name: String, tint: Color) {
        switch row.state {
        case .waiting: ("clock", palette.textSecondary.color)
        case .loading: ("photo.on.rectangle", KitTint.blue.color)
        case .sending, .verifying: ("arrow.up.circle", KitTint.blue.color)
        case .saved: ("checkmark.circle.fill", KitTint.green.color)
        case .unconfirmed: ("questionmark.circle", KitTint.orange.color)
        case .failed(.cancelledByClient): ("xmark.circle", palette.textSecondary.color)
        case .notLoaded, .unsent, .failed: ("exclamationmark.triangle.fill", KitTint.orange.color)
        }
    }
}

extension ClientPhotoQueue.State {
    var text: LocalizedStringResource {
        switch self {
        case .waiting: "Waiting"
        case let .loading(fraction): "Getting it from Photos, \(Int(fraction * 100))%"
        case let .sending(sending):
            "Sending, \(Int(sending.fraction * 100))% of \(CleanupCopy.bytes(sending.totalBytes))"
        case .verifying: "Verifying"
        case .saved: "Saved to Downloads"
        case .unconfirmed: "Sent. Check Downloads on the Mac."
        case .notLoaded: "Photos did not give this item. Open it in Photos, then tap Try Again."
        case let .unsent(reason): reason.message
        case .failed(.tooLarge): "This item is larger than 2 GB. Send a shorter video."
        case let .failed(failure): ClientFileTransferProgress.failureMessage(failure)
        }
    }

    var timeText: LocalizedStringResource? {
        guard case let .sending(sending) = self else {
            return nil
        }
        return sending.speed?.timeText(for: sending.totalBytes - min(sending.totalBytes, sending.sentBytes))
    }
}

struct PhotoSheets: ViewModifier {
    let store: WorkspaceStore

    private var isPrivacyLocked: Bool {
        store.faceIDLockController.shouldBlockVideoFrames
    }

    func body(content: Content) -> some View {
        content
            .closingSheet(
                isPresented: shown(\.isPickerPresented) { store.productivity.photos.isPickerPresented = false }
            ) {
                PhotoPickerView { items in
                    store.productivity.photos.isPickerPresented = false
                    Task { await store.sendPhotos(items) }
                }
                .ignoresSafeArea()
            }
            .closingSheet(isPresented: shown(\.isSheetPresented, onClose: store.closePhotos)) {
                PhotoTransferSheetView(store: store)
            }
    }

    private func shown(_ flag: KeyPath<ClientPhotoQueue, Bool>, onClose: @escaping () -> Void) -> Binding<Bool> {
        Binding(
            get: { !isPrivacyLocked && store.productivity.photos[keyPath: flag] },
            set: { isShown in
                if !isShown, !isPrivacyLocked, store.productivity.photos[keyPath: flag] {
                    onClose()
                }
            }
        )
    }
}
