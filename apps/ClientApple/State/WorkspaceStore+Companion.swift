import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class CompanionWords {
    let draft = AskDraft()
    private var hold = MicrophoneHold()
    private var field: UInt32?
    private var context: AskContext?

    func touch(
        _ touch: MicrophoneTouch,
        on store: WorkspaceStore,
        while allowed: @escaping @MainActor @Sendable () -> Bool
    ) {
        switch hold.take(touch, phase: draft.phase, isAsking: store.isAskingForMicrophone) {
        case .start:
            store.dismissDictationDownload()
            let context = store.askContext
            draft.start(
                with: AskingDictationInput(store: store, backend: store.dictationBackend),
                locale: store.dictationLocale,
                rules: .phone(store.productivityConfig.voiceClock)
            ) { [weak self, weak store] in
                guard let self, let store else { return false }
                return allowed() && self.canListen(on: store) && store.askContext == context
            }
        case .finish:
            Task { await draft.stop() }
        case .giveUp:
            draft.close()
        case .goOn:
            break
        }
    }

    func canListen(on store: WorkspaceStore) -> Bool {
        store.companionField != nil && store.companion.pending == nil && store.isActiveOrAsking
            && !store.isDictationInUse && !store.isMicrophoneRunning
    }

    func stopListening(on store: WorkspaceStore) {
        draft.close(because: store.isActiveOrAsking ? nil : .backgrounded)
    }

    func fieldChanged(to next: UInt32?) {
        guard let next else {
            draft.close()
            return
        }
        if let field, field != next {
            forget()
        }
        field = next
    }

    func contextChanged(to next: AskContext) {
        if let context, !context.isSameVisit(as: next) {
            forget()
        }
        context = next
    }

    func forget() {
        draft.clear()
        field = nil
    }
}

struct ClientCompanion {
    var pending: UUID?
    var context: AskContext?
    var afterOpen: ShortcutKeyStroke?
    var result: CompanionResult?
    var timeout: Task<Void, Never>?

    static func preference(_ host: String) -> String {
        "uk.co.comonad.vetro.client.companionShortcut." + host
    }
}

extension WorkspaceStore {
    var canUseCompanion: Bool {
        isSceneActive && hasCompanion
    }

    private var hasCompanion: Bool {
        negotiatedProtocolFeatures?.contains(.companion) == true && isEffectiveInputEnabled
            && inputBlockReason == nil && !needsActionOnMac && readyInputSurfaceRevision != nil && focusedWindowInfo ==
            nil
            && !ask.isRunning && !isApprovalPromptOpen && !macUnlockState.isInProgress
    }

    var companionField: UInt32? {
        guard hasCompanion, frontmostAppBundleID?.value == CompanionCommand.applicationID,
              let textFocus, !textFocus.hasSelection else { return nil }
        return textFocus.field
    }

    var companionShortcut: ShortcutKeyStroke {
        let standard = ShortcutKeyStroke(scancode: 49, modifiers: .control)
        guard let host = activeConnectedHostPublicKeyHex,
              let data = productivityConfig.toolbarDefaults?.data(forKey: ClientCompanion.preference(host)),
              data.count == 2 else { return standard }
        let key = ShortcutKeyStroke(scancode: UInt16(data[0]), modifiers: KeyModifiers(rawValue: data[1]))
        return CompanionCommand.canOpen(with: key) && key.shown != nil ? key : standard
    }

    func saveCompanionShortcut(_ key: ShortcutKeyStroke) {
        guard let host = activeConnectedHostPublicKeyHex, CompanionCommand.canOpen(with: key) else { return }
        productivityConfig.toolbarDefaults?.set(
            Data([UInt8(key.scancode), key.modifiers.rawValue]), forKey: ClientCompanion.preference(host)
        )
    }

    func openCompanion(then shortcut: ShortcutKeyStroke?) {
        guard companion.pending == nil else { return }
        companion.afterOpen = shortcut
        sendCompanion(.open)
    }

    func insertCompanionDraft(_ text: String, field: UInt32) {
        guard let words = try? AskText(text), companion.pending == nil, companionField == field else { return }
        sendCompanion(.insert(field: field, words))
    }

    func clearCompanion() {
        companion.timeout?.cancel()
        companion = ClientCompanion()
    }

    func receiveCompanion(_ result: CompanionResult, id: UUID) {
        guard companion.pending == id else { return }
        let shortcut = companion.afterOpen
        let isCurrent = companion.context == askContext && canUseCompanion
        clearCompanion()
        guard isCurrent else { return }
        if result == .opened, let shortcut {
            sendCompanion(.shortcut(shortcut))
        } else {
            companion.result = result
        }
    }

    private func sendCompanion(_ command: CompanionCommand) {
        guard canUseCompanion, let revision = readyInputSurfaceRevision else {
            clearCompanion()
            companion.result = .blocked
            return
        }
        let id = UUID()
        let message = ControlMessage.device(.companion(id: id, revision: revision, command))
        companion.pending = id
        companion.context = askContext
        companion.result = nil
        companion.timeout = Task { @MainActor [weak self] in
            guard await (try? Task.sleep(for: .seconds(12))) != nil else { return }
            self?.receiveCompanion(.unconfirmed, id: id)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let sent = await self.sendControlMessage(message) { [weak self] in
                guard let self, self.companion.pending == id, self.canUseCompanion,
                      self.companion.context == self.askContext else { return false }
                if case let .insert(field, _) = command {
                    return self.companionField == field
                }
                return true
            }
            if !sent { self.receiveCompanion(.blocked, id: id) }
        }
    }
}
