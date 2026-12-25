import CoreProtocol
import SwiftUI

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false

    var body: some View {
        if store.microphoneQuestion != nil {
            VStack(spacing: 0) {
                MicrophoneBannerView(store: store)
                notices
            }
        } else {
            notices
        }
    }

    @ViewBuilder
    private var notices: some View {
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
        } else if let transferText = store.fileTransferText,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { fileTransferBanner(transferText) }
        } else if let dictationBanner = store.dictationBanner,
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
        } else if store.gamepad.offersController, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { GamepadOffer(store: store) }
        } else if store.screenSetup.hasGamepad {
            EmptyView()
        } else if store.drawsWithPencil, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                ModeBadge(function: .pencil, stopLabel: "Stop Drawing With Pencil", onStop: store.endPencil)
            }
        } else if store.usesSimulatorFingers, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                ModeBadge(
                    function: .simulatorFingers,
                    stopLabel: "Stop Simulator Fingers",
                    onStop: store.endSimulatorFingers
                )
            }
        } else if showsGuide, let card = store.visibleGuideCard {
            WorkspaceGuideCard(store: store, card: card)
                .background(measureBannerFrame)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func bannerSlot(@ViewBuilder _ content: () -> some View) -> some View {
        ViewThatFits(in: .vertical) {
            content()
                .background(measureBannerFrame)
            ScrollView {
                content()
            }
            .environment(\.isMessageScrolling, true)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .background(measureBannerFrame)
        }
        .frame(maxHeight: .infinity, alignment: .top)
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

    private var dictationGlyph: (name: String, tint: KitTint) {
        guard !store.dictationState.isActive else {
            return ("mic.fill", .blue)
        }
        guard !store.hasDictationFailed else {
            return ("mic.slash", .orange)
        }
        return switch store.productivity.dictationDownload {
        case .running: ("arrow.down.circle", .blue)
        case .ready: ("checkmark.circle.fill", .green)
        case .asking, .failed, nil: ("mic.slash", .orange)
        }
    }

    private func dictationBannerView(_ banner: ClientDictationBanner) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: dictationGlyph.name, tint: dictationGlyph.tint)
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
            if store.isDictationBannerRunning {
                KitBannerButton(title: "Stop") {
                    Task { await store.stopDictationBanner() }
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
