import CoreProtocol
import Foundation
import SwiftUI

struct ClientMenuState: Equatable {
    var isSheetPresented = false
    var word = ""
    var searchID: UUID?
    var outcome: MenuSearchOutcome?
    var hasNoAnswer = false
    var runID: UUID?
    var pressCount = 0
    var notice: LocalizedStringResource?
    var kept: [MenuCommandName] = []

    var searchText: MenuSearchText? {
        try? MenuSearchText(word.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var rows: [MenuCommandMatch] {
        if case let .found(matches) = outcome { matches.rows } else { [] }
    }
}

extension WorkspaceStore {
    private static let menuTypingPause = Duration.milliseconds(150)

    var menus: ClientMenuState {
        productivity.menus
    }

    var menuBlockReason: InputBlockReason? {
        inputBlockReason == .passwordField ? nil : inputBlockReason
    }

    var canUseMenuCommands: Bool {
        isEffectiveInputEnabled && menuBlockReason == nil && isMenuSearchKnownToMac
    }

    var isMenuSearchKnownToMac: Bool {
        negotiatedProtocolFeatures?.contains(.menuCommands) == true
    }

    var keptCommandsOfFrontApp: [MenuCommandName] {
        guard let app = frontmostAppBundleID, isMenuSearchKnownToMac else {
            return []
        }
        return menus.kept.filter { $0.app == app }
    }

    func openMenuSearch() {
        loadKeptMenuCommands()
        productivity.menus.isSheetPresented = true
    }

    func closeMenuSearch() {
        productivity.menuSearchTask?.cancel()
        productivity.menus.isSheetPresented = false
        productivity.menus.word = ""
        forgetMenuAnswer()
    }

    func setMenuSearchWord(_ word: String) {
        guard word != menus.word else {
            return
        }
        productivity.menus.word = word
        searchMenus(after: Self.menuTypingPause)
    }

    func searchMenus(after pause: Duration = .zero) {
        productivity.menuSearchTask?.cancel()
        productivity.menus.searchID = nil
        productivity.menus.hasNoAnswer = false
        guard let text = menus.searchText, canUseMenuCommands else {
            forgetMenuAnswer()
            return
        }
        let id = UUID()
        productivity.menus.searchID = id
        let answerLimit = productivityConfig.menuAnswerLimit
        productivity.menuSearchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else {
                return
            }
            await self?.sendControlMessage(.searchMenuCommands(requestID: id, text: text))
            try? await Task.sleep(for: answerLimit)
            guard let self, !Task.isCancelled, self.menus.searchID == id else {
                return
            }
            self.forgetMenuAnswer()
            self.productivity.menus.hasNoAnswer = true
        }
    }

    func handleIncomingMenuSearchAnswer(requestID: UUID, outcome: MenuSearchOutcome) {
        guard menus.searchID == requestID else {
            return
        }
        productivity.menus.searchID = nil
        productivity.menus.outcome = outcome
    }

    func runMenuCommand(_ command: MenuCommandName) async {
        guard menus.runID == nil else {
            return
        }
        closeMenuSearch()
        guard canUseMenuCommands, let revision = readyInputSurfaceRevision else {
            showMenuRefusal()
            return
        }
        let id = UUID()
        let blockCount = screenState.blockCount
        productivity.menus.runID = id
        productivity.menus.notice = nil
        let isSent = await sendControlMessage(
            .runMenuCommand(requestID: id, surfaceRevision: revision, command),
            while: { [weak self] in self?.isMenuRunWanted(id, sinceBlock: blockCount) == true }
        )
        guard isSent else {
            if menus.runID == id {
                productivity.menus.runID = nil
                showMenuRefusal()
            }
            return
        }
        try? await Task.sleep(for: productivityConfig.menuAnswerLimit)
        if menus.runID == id {
            handleIncomingMenuRunResult(requestID: id, outcome: .unconfirmed)
        }
    }

    func handleIncomingMenuRunResult(requestID: UUID, outcome: MenuRunOutcome) {
        guard menus.runID == requestID else {
            return
        }
        productivity.menus.runID = nil
        switch outcome {
        case .pressed:
            productivity.menus.pressCount += 1
            AccessibilityNotification.Announcement(String(localized: "Command sent")).post()
        case .inputBlocked where inputBlockReason != nil:
            showInputBlockNotice()
        default:
            showMenuNotice(Self.menuRunNotice(for: outcome))
        }
    }

    private func isMenuRunWanted(_ id: UUID, sinceBlock blockCount: Int) -> Bool {
        menus.runID == id && canUseMenuCommands && screenState.blockCount == blockCount
    }

    private func showMenuRefusal() {
        if inputBlockReason != nil {
            showInputBlockNotice()
        } else {
            showMenuNotice(
                isEffectiveInputEnabled ? Self.menuRunNotice(for: .notReady) : "This Mac is read-only."
            )
        }
    }

    private func showMenuNotice(_ notice: LocalizedStringResource) {
        productivity.menus.notice = notice
        AccessibilityNotification.Announcement(String(localized: notice)).post()
    }

    func dismissMenuNotice() {
        productivity.menus.notice = nil
    }

    func setKept(_ isKept: Bool, _ command: MenuCommandName) {
        guard let hostKey = activeConnectedHostPublicKeyHex else {
            return
        }
        productivity.menus.kept.removeAll { $0 == command }
        if isKept {
            productivity.menus.kept.append(command)
            setShortcutBarVisible(true)
        }
        KeptMenuCommands.save(menus.kept, hostKey: hostKey, to: productivityConfig.toolbarDefaults)
    }

    func loadKeptMenuCommands() {
        productivity.menus.kept = activeConnectedHostPublicKeyHex.map {
            KeptMenuCommands.load(hostKey: $0, from: productivityConfig.toolbarDefaults)
        } ?? []
    }

    func clearMenuState() {
        productivity.menuSearchTask?.cancel()
        productivity.menus = ClientMenuState(kept: menus.kept)
    }

    func applyMenuControl(_ message: ControlMessage) {
        switch message {
        case let .menuSearchAnswer(requestID, outcome):
            handleIncomingMenuSearchAnswer(requestID: requestID, outcome: outcome)
        case let .menuRunResult(requestID, outcome):
            handleIncomingMenuRunResult(requestID: requestID, outcome: outcome)
        default:
            break
        }
    }

    private func forgetMenuAnswer() {
        productivity.menus.searchID = nil
        productivity.menus.outcome = nil
        productivity.menus.hasNoAnswer = false
    }

    private static func menuRunNotice(for outcome: MenuRunOutcome) -> LocalizedStringResource {
        switch outcome {
        case .pressed, .unconfirmed: "The Mac app gave no answer. Look at the Mac before you try again."
        case let .inputBlocked(reason): reason.title
        case .notReady: "The Mac picture changed. Try again."
        case .appNotInFront: "The app of this command is not in front."
        case .commandNotFound: "This command is not in the menus now."
        case .commandOff: "This command is not available now."
        case .accessNeeded: "Allow Accessibility for this app in System Settings on the Mac."
        case .notResponding: "The Mac app does not respond."
        }
    }
}
