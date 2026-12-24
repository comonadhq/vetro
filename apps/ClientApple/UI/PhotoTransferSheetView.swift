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
                    KitPrimaryButton(title: "Cancel Transfer") {
                        Task { await store.cancelPhotos() }
                    }
                    .disabled(store.productivity.photos.isCancelled)
                    .accessibilityIdentifier("photos.cancel")
                } else {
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
        case let .loading(fraction), let .sending(fraction): fraction
        case .waiting, .verifying, .saved, .unconfirmed, .notLoaded, .failed: nil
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
        case .notLoaded, .failed: ("exclamationmark.triangle.fill", KitTint.orange.color)
        }
    }
}

extension ClientPhotoQueue.State {
    var text: LocalizedStringResource {
        switch self {
        case .waiting: "Waiting"
        case let .loading(fraction): "Getting it from Photos, \(Int(fraction * 100))%"
        case let .sending(fraction): "Sending, \(Int(fraction * 100))%"
        case .verifying: "Verifying"
        case .saved: "Saved to Downloads"
        case .unconfirmed: "Sent. Check Downloads on the Mac."
        case .notLoaded: "Photos did not give this item. Open it in Photos, then send it again."
        case let .failed(failure): ClientFileTransferProgress.failureMessage(failure)
        }
    }
}

struct PhotoSheets: ViewModifier {
    let store: WorkspaceStore
    let isPrivacyLocked: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: shown(\.isPickerPresented)) {
                PhotoPickerView { items in
                    store.productivity.photos.isPickerPresented = false
                    Task { await store.sendPhotos(items) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: shown(\.isSheetPresented)) {
                PhotoTransferSheetView(store: store)
            }
    }

    private func shown(_ flag: WritableKeyPath<ClientPhotoQueue, Bool>) -> Binding<Bool> {
        Binding(
            get: { !isPrivacyLocked && store.productivity.photos[keyPath: flag] },
            set: { isShown in
                if !isPrivacyLocked {
                    store.productivity.photos[keyPath: flag] = isShown
                }
            }
        )
    }
}
