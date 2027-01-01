import CoreProtocol
import SwiftUI

struct MessageValues {
    let guideCard: GuideCard?
    let pictureTool: PictureTool?
    #if VETRO_CALL_MICROPHONE
        let microphoneQuestion: MicrophoneQuestion?
    #endif
}

extension WorkspaceStore {
    var messageValues: MessageValues {
        #if VETRO_CALL_MICROPHONE
            MessageValues(guideCard: visibleGuideCard, pictureTool: pictureTool, microphoneQuestion: microphoneQuestion)
        #else
            MessageValues(guideCard: visibleGuideCard, pictureTool: pictureTool)
        #endif
    }
}

struct WorkspaceMessageView: View {
    let store: WorkspaceStore
    let kind: MessageKind
    let values: MessageValues
    var closesPage = false
    var sideInset: CGFloat = 12
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch kind {
        case .approvalAsks, .approvalWaits, .approvalResult, .fingerStep, .askRuns, .askEnded, .jobAsks, .jobEnded,
             .jobRuns:
            strip
        case .inputBlock, .passwordField, .fileTransfer, .openMicrophone, .dictation, .guide:
            stateMessage
        case .microphoneAsks, .controllerOffer, .pencilOffer, .pictureMode, .awayAccess:
            deviceMessage
        case .surfaceNotice, .displayFitted, .unlockNotice, .passwordFillNotice, .biometricReconfirm, .macPrompt,
             .menuNotice, .clipboard, .hostClipboard, .power, .hostUpdate:
            notice
        }
    }

    @ViewBuilder private var strip: some View {
        switch kind {
        case .fingerStep, .askRuns, .askEnded:
            if let ask = store.visibleAsk {
                AskStripView(store: store, ask: ask)
            }
        case .jobAsks, .jobEnded, .jobRuns:
            if let board = store.jobBoard {
                JobStripView(store: store, board: board, closesPage: closesPage, sideInset: sideInset)
            }
        default:
            if let card = store.approvalCard {
                ApprovalStripView(store: store, card: card, closesPage: closesPage, sideInset: sideInset)
            }
        }
    }

    @ViewBuilder private var deviceMessage: some View {
        switch kind {
        case .microphoneAsks:
            #if VETRO_CALL_MICROPHONE
                if let question = values.microphoneQuestion {
                    MicrophoneBannerView(store: store, question: question)
                }
            #endif
        case .controllerOffer:
            GamepadOffer(store: store)
        case .pencilOffer:
            PencilOffer(store: store)
        case .awayAccess:
            AwayMessage(store: store)
        default:
            switch values.pictureTool {
            case .pencil:
                ModeBadge(function: .pencil, stopLabel: "Stop Drawing With Pencil", onStop: store.endPencil)
            case .simulatorFingers:
                ModeBadge(
                    function: .simulatorFingers,
                    stopLabel: "Stop Simulator Fingers",
                    onStop: store.endSimulatorFingers
                )
            case nil:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var stateMessage: some View {
        switch kind {
        case .fileTransfer:
            if let text = store.fileTransferText {
                fileTransferBanner(text)
            }
        case .openMicrophone, .dictation:
            if let banner = store.dictationBanner {
                dictationBannerView(banner)
            }
        case .guide:
            if let guideCard = values.guideCard {
                WorkspaceGuideCard(store: store, card: guideCard)
            }
        default:
            if let reason = store.visibleInputBlock {
                InputBlockBannerView(store: store, notice: store.blockNotice(for: reason))
            } else if store.screenState.fieldLeave.hasLeft {
                dismissibleStatusBanner(
                    ClientFieldLeave.leftText,
                    systemImage: "checkmark.circle.fill",
                    onDismiss: store.dismissInputBlockNotice
                )
            }
        }
    }

    @ViewBuilder private var notice: some View {
        switch kind {
        case .surfaceNotice:
            surfaceBanner
        case .displayFitted:
            FitMessage(store: store)
        case .unlockNotice:
            biometricAwareStatusBanner(
                store.macUnlockState.noticeMessage,
                systemImage: store.macUnlockState.isFailureNotice ? "exclamationmark.triangle.fill" : "lock.open.fill",
                tint: store.macUnlockState.isFailureNotice ? .caution : .blue,
                offersReconfirm: store.macUnlockState.isFailureNotice && store.canOfferBiometricReconfirm,
                onDismiss: store.dismissMacUnlockNotice
            )
        case .passwordFillNotice:
            biometricAwareStatusBanner(
                store.passwordFillState.noticeMessage,
                systemImage: store.passwordFillState.isFailureNotice
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                tint: store.passwordFillState.isFailureNotice ? .caution : .blue,
                offersReconfirm: store.passwordFillState.isFailureNotice && store.canOfferBiometricReconfirm,
                onDismiss: store.dismissPasswordFillNotice
            )
        case .biometricReconfirm:
            biometricReconfirmBanner
        case .macPrompt:
            if let prompt = store.visibleMacPrompt {
                macPromptBanner(prompt)
            }
        case .menuNotice:
            let isSent = store.menus.notice == nil
            dismissibleStatusBanner(
                isSent ? store.menus.sentText : store.menus.notice,
                systemImage: isSent ? "checkmark.circle.fill" : "command",
                tint: isSent ? .green : .blue,
                onDismiss: store.dismissMenuNotice
            )
        case .clipboard:
            if let text = store.clipboardPushStatus.noticeText {
                clipboardBanner(text)
            }
        case .hostClipboard:
            dismissibleStatusBanner(
                store.productivity.hostClipboardNotice,
                systemImage: "doc.on.clipboard",
                onDismiss: store.dismissHostClipboardNotice
            )
        case .power:
            dismissibleStatusBanner(
                store.lastPowerActionNotice, systemImage: "power", onDismiss: store.clearPowerActionNotice
            )
        default:
            dismissibleStatusBanner(
                store.hostUpdateState.completionNotice,
                systemImage: "checkmark.circle.fill",
                onDismiss: store.dismissHostUpdateCompletionNotice
            )
        }
    }

    @ViewBuilder
    private func macPromptBanner(_ prompt: MacPrompt) -> some View {
        let offersBiometricFill = prompt.supportsBiometricPasswordFill
            && store.canOfferBiometricPasswordFill(for: .systemPrompt)
        let isFilling = store.passwordFillState.isInProgress
        let needsCheck = store.needsBiometricCheckForMacAction
        let fillTitle: LocalizedStringResource = needsCheck
            ? store.faceIDLockController.lockPresentation.fillPasswordButtonTitle
            : "Fill Mac Password"
        KitBanner {
            KitBannerSymbol(
                systemImage: offersBiometricFill
                    ? (needsCheck ? store.faceIDLockController.lockPresentation.systemImage : "key.fill")
                    : prompt.systemImage,
                tint: offersBiometricFill ? .blue : .caution
            )
        } message: {
            Text(isFilling ? "Filling Mac password..." : store.macPromptMessage(for: prompt))
        } actions: {
            if isFilling {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44, height: 44)
            } else {
                if offersBiometricFill {
                    KitBannerButton(title: fillTitle, tint: KitPalette.standard.textConsent.color) {
                        Task { _ = await store.requestBiometricPasswordFill(target: .systemPrompt) }
                    }
                    .accessibilityIdentifier("workspace.fillMacPasswordButton")
                }
                KitBannerButton(title: "Dismiss", action: store.dismissMacPromptNotice)
            }
        }
        .accessibilityIdentifier("workspace.macPromptBanner")
    }

    private func fileTransferBanner(_ message: LocalizedStringResource) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: store.fileTransferProgress.symbolName)
        } message: {
            Text(message)
        } actions: {
            if store.fileTransferProgress.canCancel {
                KitBannerButton(title: "Cancel") {
                    Task { await store.cancelTransfer() }
                }
            } else if !store.fileTransferProgress.isActive {
                if store.offersSpaceForFile {
                    KitBannerButton(title: "Free Up Space") {
                        Task { await store.freeUpSpaceForFiles() }
                    }
                }
                KitBannerButton(title: "Dismiss", action: store.dismissFileTransferProgress)
            }
        }
    }

    private func clipboardBanner(_ message: LocalizedStringResource) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: "doc.on.clipboard")
        } message: {
            Text(message)
        } actions: {
            if store.offersClipboardImageAsFile {
                KitBannerButton(title: "Send as File") {
                    Task { await store.sendLargeClipboardImageAsFile() }
                }
            }
            if store.clipboardPushStatus == .applied {
                KitBannerButton(title: "Paste") { Task { await store.pasteOnTheMac() } }
                    .accessibilityIdentifier("workspace.pasteOnTheMac")
            }
            KitBannerButton(title: "Dismiss", action: store.dismissClipboardPushStatus)
        }
    }

    private var dictationGlyph: (name: String, tint: KitTint) {
        guard !store.dictationState.isActive else {
            return ("mic.fill", store.dictationState.microphoneTint)
        }
        guard !store.hasDictationFailed else {
            return ("mic.slash", .caution)
        }
        return switch store.productivity.dictationDownload {
        case .running: ("arrow.down.circle", .blue)
        case .ready: ("checkmark.circle.fill", .green)
        case .asking, .failed, nil: ("mic.slash", .caution)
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
                if store.canGoOnDictating {
                    KitBannerButton(title: "Speak") { Task { await store.toggleDictation() } }
                }
                if store.isMicrophoneRefused {
                    KitBannerButton(title: "Open Settings") { AppSettings.url.map { openURL($0) } }
                }
                KitBannerButton(title: "Dismiss", action: store.dismissDictationBanner)
            }
        }
    }

    @ViewBuilder
    private func dismissibleStatusBanner(
        _ message: LocalizedStringResource?,
        systemImage: String,
        tint: KitTint = .blue,
        onDismiss: @escaping () -> Void
    ) -> some View {
        if let message {
            KitBanner {
                KitBannerSymbol(systemImage: systemImage, tint: tint)
            } message: {
                Text(message)
            } actions: {
                KitBannerButton(title: "Dismiss", action: onDismiss)
            }
        }
    }
}

private extension WorkspaceMessageView {
    @ViewBuilder var surfaceBanner: some View {
        if let message = store.displayFocusState.surfaceNoticeBanner {
            KitBanner {
                KitBannerSymbol(
                    systemImage: store.isSample ? "desktopcomputer" : "display.trianglebadge.exclamationmark",
                    tint: store.isSample ? .blue : .caution
                )
            } message: {
                Text(message)
            } actions: {
                if store.offersTheOnlyDisplay {
                    KitBannerButton(title: VetroFunction.vetroDisplay.title, action: store.makeTheOnlyDisplay)
                        .accessibilityHint(Text(VetroFunction.vetroDisplay.sentence))
                        .accessibilityIdentifier("workspace.makeTheOnlyDisplay")
                }
                KitBannerButton(title: "Dismiss", action: store.dismissSurfaceNotice)
            }
        }
    }

    @ViewBuilder
    var biometricReconfirmBanner: some View {
        if store.biometricReconfirmState.isWaitingForMac {
            KitBanner {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 24, height: 24)
            } message: {
                Text(store.biometryQuestionOnMac)
            } actions: {
                if let endsAt = store.biometricReconfirmState.endsAt {
                    ApprovalTimeText(endsAt: endsAt)
                        .font(.footnote)
                        .foregroundStyle(KitPalette.standard.textSecondary.color)
                }
                KitBannerButton(title: "Cancel") {
                    Task { await store.cancelBiometricReconfirm() }
                }
            }
            .accessibilityIdentifier("workspace.biometricReconfirmWaiting")
        } else {
            biometricAwareStatusBanner(
                store.biometricReconfirmState.noticeMessage,
                systemImage: store.biometricReconfirmState.isFailureNotice
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                tint: store.biometricReconfirmState.isFailureNotice ? .caution : .blue,
                offersReconfirm: store.biometricReconfirmState.isFailureNotice && store.canOfferBiometricReconfirm,
                onDismiss: store.dismissBiometricReconfirmNotice
            )
        }
    }

    @ViewBuilder
    func biometricAwareStatusBanner(
        _ message: LocalizedStringResource?,
        systemImage: String,
        tint: KitTint = .blue,
        offersReconfirm: Bool,
        onDismiss: @escaping () -> Void
    ) -> some View {
        if let message {
            KitBanner {
                KitBannerSymbol(systemImage: systemImage, tint: tint)
            } message: {
                Text(message)
            } actions: {
                if offersReconfirm {
                    KitBannerButton(title: "Confirm on Mac") {
                        Task { _ = await store.requestBiometricReconfirm() }
                    }
                    .accessibilityIdentifier("workspace.confirmBiometricsOnMac")
                }
                KitBannerButton(title: "Dismiss", action: onDismiss)
            }
        }
    }
}
