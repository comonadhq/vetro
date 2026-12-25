import CoreProtocol
import SwiftUI

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false

    var body: some View {
        if let notice = store.displayFocusState.surfaceNoticeBanner,
           store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(
                    notice,
                    systemImage: "display.trianglebadge.exclamationmark",
                    tint: .orange,
                    onDismiss: store.dismissSurfaceNotice
                )
            }
        } else if case let .notice(unlockNotice, isFailure) = store.macUnlockBannerPresentation {
            bannerSlot {
                dismissibleStatusBanner(
                    unlockNotice,
                    systemImage: isFailure ? "exclamationmark.triangle.fill" : "lock.open.fill",
                    tint: isFailure ? .orange : .blue
                ) { store.dismissMacUnlockNotice() }
            }
        } else if store.macUnlockBannerPresentation == .prompt {
            bannerSlot { WorkspaceMacUnlockBannerView(store: store) }
        } else if let inputBlock = store.visibleInputBlock {
            bannerSlot {
                InputBlockBannerView(reason: inputBlock, nextStep: store.nextStep(for: inputBlock)) {
                    store.dismissInputBlockNotice()
                }
            }
        } else if let menuNotice = store.menus.notice {
            bannerSlot { dismissibleStatusBanner(menuNotice, systemImage: "command") { store.dismissMenuNotice() } }
        } else if let transferText = store.fileTransferProgress.summaryText,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { fileTransferBanner(transferText) }
        } else if let dictationBanner = store.dictationState.banner,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { dictationBannerView(dictationBanner) }
        } else if let clipText = store.clipboardPushStatus.noticeText,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(clipText, systemImage: "doc.on.clipboard") {
                    store.dismissClipboardPushStatus()
                }
            }
        } else if let powerText = store.lastPowerActionNotice, store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { dismissibleStatusBanner(powerText, systemImage: "power") { store.clearPowerActionNotice() } }
        } else if let updateNotice = store.hostUpdateState.completionNotice, store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(updateNotice, systemImage: "checkmark.circle.fill") {
                    store.dismissHostUpdateCompletionNotice()
                }
            }
        } else if showsGuide, let card = store.visibleGuideCard {
            bannerSlot { WorkspaceGuideCard(store: store, card: card) }
        }
    }

    private func bannerSlot(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content()
                .background(measureBannerFrame)
            Spacer(minLength: 0)
        }
        .zIndex(5)
    }

    private var measureBannerFrame: some View {
        GeometryReader { bannerProxy in
            Color.clear.preference(
                key: WorkspaceRegionFramesKey.self,
                value: WorkspaceMeasuredFrames(
                    statusBannerFrame: bannerProxy.frame(in: .named(WorkspaceRootView.workspaceCoordinateSpace))
                )
            )
        }
    }

    private func fileTransferBanner(_ message: LocalizedStringResource) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: store.fileTransferProgress.symbolName)
        } message: {
            Text(message)
        } actions: {
            if store.fileTransferProgress.canCancel {
                KitBannerButton(title: "Cancel") {
                    Task { await store.cancelActiveFileTransfer() }
                }
            } else if !store.fileTransferProgress.isActive {
                KitBannerButton(title: "Dismiss", action: store.dismissFileTransferProgress)
            }
        }
    }

    private func dictationBannerView(_ banner: ClientDictationBanner) -> some View {
        let isActive = store.dictationState.isActive
        return KitBanner {
            KitBannerSymbol(systemImage: isActive ? "mic.fill" : "mic.slash", tint: isActive ? .blue : .orange)
        } message: {
            switch banner {
            case let .localized(resource):
                Text(resource)
            case let .verbatim(text):
                Text(verbatim: text)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
        } actions: {
            if isActive {
                KitBannerButton(title: "Stop") {
                    Task { await store.stopDictation() }
                }
            } else {
                KitBannerButton(title: "Dismiss", action: store.dismissDictationBanner)
            }
        }
    }

    private func dismissibleStatusBanner(
        _ message: LocalizedStringResource,
        systemImage: String,
        tint: KitTint = .blue,
        onDismiss: @escaping () -> Void
    ) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: systemImage, tint: tint)
        } message: {
            Text(message)
        } actions: {
            KitBannerButton(title: "Dismiss", action: onDismiss)
        }
    }
}
