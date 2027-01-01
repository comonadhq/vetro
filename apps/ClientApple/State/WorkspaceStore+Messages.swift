import CoreGraphics
import CoreProtocol
import Foundation

struct PanelContent: Equatable {
    let messages: [MessageID]
    let approval: ApprovalContent?
    let job: JobContent?
    let ask: AskState?

    struct ApprovalContent: Equatable {
        let id: UUID?
        let phase: ApprovalCardPhase?
        let problem: LocalizedStringResource?
        let canApprove: Bool
    }

    struct JobContent: Equatable {
        let dialog: JobDialog?
        let waitingFor: UUID?
        let result: JobAnswerResult?
        let hasChanged: Bool
    }
}

extension WorkspaceStore {
    var openMessages: [OpenMessage] {
        guard !faceIDLockController.shouldBlockVideoFrames else {
            return []
        }
        let always = [approvalMessage, askMessage, jobMessage, menuMessage]
        let connected = connectionState.isConnected ? macMessages + noticesOfTheSession : []
        let guide = visibleGuideCard.map { _ in OpenMessage(.guide, words: nil) }
        return (always + connected + deviceMessages + [guide]).compactMap(\.self)
    }

    func messages(in place: MessagePlace) -> [OpenMessage] {
        let open = openMessages.filter { place.takes($0.id.kind) }
        return MessagePlan(Set(open.map(\.id.kind))).visible.compactMap { kind in open.first { $0.id.kind == kind } }
    }

    func takeWords(in place: MessagePlace) -> String? {
        let block = [blockedMessage].compactMap(\.self)
        let visible = (place.showsBlockedPanel ? block : []) + messages(in: place)
        let words = screenState.voice.take(visible, of: openMessages + block)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    func messagesThatEnd(in place: MessagePlace) -> [MessageID] {
        isSceneActive ? messages(in: place).filter(\.endsByItself).map(\.id) : []
    }

    func endMessages(_ ids: [MessageID]) {
        for id in ids where openMessages.contains(where: { $0.id == id }) {
            switch id.kind {
            case .inputBlock, .passwordField: dismissInputBlockNotice()
            case .surfaceNotice: dismissSurfaceNotice()
            case .unlockNotice: dismissMacUnlockNotice()
            case .passwordFillNotice: dismissPasswordFillNotice()
            case .biometricReconfirm: dismissBiometricReconfirmNotice()
            case .clipboard: dismissClipboardPushStatus()
            case .power: clearPowerActionNotice()
            case .menuNotice: dismissMenuNotice()
            case .controllerOffer, .pencilOffer, .displayFitted: endOffer(id.kind)
            case .dictation: dismissDictationBanner()
            default: break
            }
        }
    }

    private func endOffer(_ kind: MessageKind) {
        switch kind {
        case .controllerOffer: endControllerOffer()
        case .pencilOffer: endPencilOffer()
        case .displayFitted: advanceFit(.messageEnded)
        default: break
        }
    }

    var panelContent: PanelContent? {
        guard isAnswerPanelOpen else {
            return nil
        }
        return PanelContent(
            messages: messages(in: .panel).map(\.id),
            approval: isApprovalPanelOpen ? PanelContent.ApprovalContent(
                id: approvals.openID,
                phase: approvalCard?.phase,
                problem: approvals.problem,
                canApprove: approvals.canApprove
            ) : nil,
            job: isJobPanelOpen ? PanelContent.JobContent(
                dialog: jobs.board.dialog,
                waitingFor: jobs.board.waitingFor,
                result: jobs.board.result,
                hasChanged: jobs.hasChanged
            ) : nil,
            ask: isAskPanelOpen ? ask.state : nil
        )
    }

    var isFingerStepShown: Bool {
        messages(in: .workspace(isCovered: false, showsGuide: false)).first?.id.kind == .fingerStep
    }

    func isFingerStripLow(on picture: CGSize, above freeHeight: CGFloat) -> Bool {
        guard isFingerStepShown, let step = ask.fingerStep else {
            return false
        }
        let frame = cursorState.containerRect(
            of: step.target.frame.unitRect, in: picture, videoSize: videoRenderer.videoSize
        )
        return frame.midY < freeHeight / 2
    }

    private var approvalMessage: OpenMessage? {
        guard let card = approvalCard else {
            return nil
        }
        let key = card.id.uuidString
        if card.isAsking {
            return OpenMessage(
                .approvalAsks, key: key, words: String(localized: "\(approvals.macName) asks for an answer.")
            )
        }
        guard card.phase.isOver else {
            return OpenMessage(
                .approvalWaits, key: key, words: String(localized: card.progressText(on: approvals.macName))
            )
        }
        let result = card.result(on: approvals.macName)
        return OpenMessage(.approvalResult, key: key, words: result.map { Self.words($0.title, $0.sentence) })
    }

    private var askMessage: OpenMessage? {
        guard let ask = visibleAsk, !isAskPanelOpen, ask.state != .proposed else {
            return nil
        }
        let kind: MessageKind = ask.fingerStep != nil ? .fingerStep : ask.isRunning ? .askRuns : .askEnded
        return OpenMessage(
            kind,
            key: "\(ask.attempt)",
            words: String(localized: ask.title) + ". " + sentence(of: ask)
        )
    }

    private var jobMessage: OpenMessage? {
        guard let board = jobBoard, !isJobPanelOpen else {
            return nil
        }
        if needsActionOnMac, board.dialog != nil {
            return nil
        }
        let kind: MessageKind = board.dialog != nil ? .jobAsks : board.isOver ? .jobEnded : .jobRuns
        return OpenMessage(
            kind,
            key: (board.dialog?.id ?? board.followedID)?.uuidString ?? "",
            words: kind == .jobRuns ? nil : String(localized: board.headline) + ". " + board.detail(on: jobs.macName)
        )
    }

    private var menuMessage: OpenMessage? {
        menus.notice.map { Self.notice(.menuNotice, $0, number: menus.noticeCount) }
            ?? menus.sentText.map { Self.notice(.menuNotice, $0, number: menus.pressCount, endsByItself: true) }
    }

    private var macMessages: [OpenMessage?] {
        [
            displayFocusState.surfaceNoticeBanner.map {
                Self.notice(.surfaceNotice, $0, number: displayFocusState.noticeCount, endsByItself: isSample)
            },
            fitMessage,
            blockedPanel?.reason == .screenLocked ? nil : macUnlockState.noticeMessage.map {
                Self.notice(
                    .unlockNotice,
                    $0,
                    number: macUnlockState.noticeCount,
                    endsByItself: !macUnlockState.isFailureNotice
                )
            },
            passwordFillState.noticeMessage.map {
                Self.notice(
                    .passwordFillNotice,
                    $0,
                    number: passwordFillState.noticeCount,
                    endsByItself: !passwordFillState.isFailureNotice
                )
            },
            biometricReconfirmMessage,
            blockMessage,
            visibleMacPrompt.flatMap { prompt -> OpenMessage? in
                guard !isMacPromptHandledInPasswordBar(prompt) else {
                    return nil
                }
                return OpenMessage(
                    .macPrompt,
                    key: "\(screenState.macPromptCount)",
                    words: String(localized: macPromptMessage(for: prompt))
                )
            }
        ]
    }

    private func isMacPromptHandledInPasswordBar(_ prompt: MacPrompt) -> Bool {
        guard prompt.supportsBiometricPasswordFill, isPasswordInputActive else {
            return false
        }
        return textFocus?.isPassword == true || canOfferBiometricPasswordFill(for: .systemPrompt)
    }

    private var biometricReconfirmMessage: OpenMessage? {
        if biometricReconfirmState.isWaitingForMac {
            return OpenMessage(
                .biometricReconfirm,
                key: "waiting-\(biometricReconfirmState.activeRequestID?.uuidString ?? "")",
                words: String(localized: biometryQuestionOnMac),
                endsByItself: false
            )
        }
        return biometricReconfirmState.noticeMessage.map {
            Self.notice(
                .biometricReconfirm,
                $0,
                number: biometricReconfirmState.noticeCount,
                endsByItself: !biometricReconfirmState.isFailureNotice
            )
        }
    }

    private var blockMessage: OpenMessage? {
        let leave = screenState.fieldLeave
        switch visibleInputBlock {
        case .passwordField:
            return OpenMessage(
                .passwordField,
                key: leave.isStillOpen ? "still-open-\(leave.endedNumber)" : "open",
                words: Self.sentences(fieldNotice.title, fieldNotice.nextStep),
                endsByItself: !isLeavingField
            )
        case _? where blockOfTheWholeMac != nil:
            return nil
        case let reason?:
            return OpenMessage(
                .inputBlock,
                key: "\(reason)",
                words: Self.sentences(reason.title, nextStep(for: reason)),
                endsByItself: true
            )
        case nil:
            let words = String(localized: ClientFieldLeave.leftText)
            return leave.hasLeft
                ? OpenMessage(.passwordField, key: "left-\(leave.endedNumber)", words: words, endsByItself: true) : nil
        }
    }

    private var noticesOfTheSession: [OpenMessage?] {
        [
            fileTransferText.map { text in
                OpenMessage(.fileTransfer, key: "\(fileTransferProgress.isActive)", words: String(localized: text))
            },
            dictationBanner.map { banner in
                OpenMessage(
                    dictationState.isActive ? .openMicrophone : .dictation,
                    key: "\(isDictationBannerRunning)",
                    words: isDictationBannerRunning || spokenDownloadEnd != nil ? nil : banner.words,
                    endsByItself: isDictationNews
                )
            },
            clipboardPushStatus.noticeText.map {
                Self.notice(
                    .clipboard,
                    $0,
                    number: productivity.clipboardNoticeCount,
                    endsByItself: clipboardPushStatus == .applied
                )
            },
            productivity.hostClipboardNotice.map {
                Self.notice(.hostClipboard, $0, number: productivity.hostClipboardNoticeCount)
            },
            lastPowerActionNotice.map {
                Self.notice(
                    .power,
                    $0,
                    number: productivity.powerNoticeCount,
                    endsByItself: productivity.isPowerActionDone
                )
            },
            hostUpdateState.completionNotice.map { Self.notice(.hostUpdate, $0, number: 0) }
        ]
    }

    private var microphoneMessage: OpenMessage? {
        #if VETRO_CALL_MICROPHONE
            microphoneQuestion.map { question in
                OpenMessage(
                    .microphoneAsks,
                    key: "\(question.revision) \(productivity.devices.microphone.startNumber)",
                    words: MicrophoneBannerView.spokenWords(
                        for: question,
                        hasProblem: productivity.devices.microphone.hasProblem
                    )
                )
            }
        #else
            nil
        #endif
    }

    private var deviceMessages: [OpenMessage?] {
        [
            microphoneMessage,
            gamepad.offersController && canOfferController
                ? OpenMessage(.controllerOffer, words: String(localized: GamepadOffer.question), endsByItself: true)
                : nil,
            productivity.devices.offersPencil && canOfferPencil
                ? OpenMessage(.pencilOffer, words: String(localized: PencilOffer.question), endsByItself: true) : nil,
            macToFinishInSession.map { mac in
                OpenMessage(.awayAccess, key: mac.publicKeyHex, words: String(localized: AwayMessage.text))
            },
            pictureTool.map { OpenMessage(.pictureMode, key: $0.rawValue, words: nil) }
        ]
    }

    private static func notice(
        _ kind: MessageKind,
        _ text: LocalizedStringResource,
        number: Int,
        endsByItself: Bool = false
    ) -> OpenMessage {
        OpenMessage(kind, key: "\(number) \(text.key)", words: String(localized: text), endsByItself: endsByItself)
    }

    private static func sentences(_ first: LocalizedStringResource, _ second: LocalizedStringResource) -> String {
        String(localized: first) + " " + String(localized: second)
    }

    private static func words(_ title: LocalizedStringResource, _ sentence: LocalizedStringResource) -> String {
        String(localized: title) + ". " + String(localized: sentence)
    }
}

private extension ClientDictationBanner {
    var words: String {
        switch self {
        case let .localized(text): String(localized: text)
        case let .verbatim(text): text
        }
    }
}
