import CoreProtocol
import Foundation

struct KeptCommandCheck: Equatable {
    let id: UUID
    let command: MenuCommandName
    let rest: [MenuCommandName]
}

struct MenuRun: Equatable {
    let id: UUID
    let command: MenuCommandName
}

struct ClientMenuState: Equatable {
    private static let mostRecent = 5

    var isSheetPresented = false
    var word = ""
    var searchID: UUID?
    var outcome: MenuSearchOutcome?
    var hasNoAnswer = false
    var run: MenuRun?
    private(set) var pressCount = 0
    private(set) var recent: [MenuCommandName] = []
    var sent: MenuCommandName?
    var notice: LocalizedStringResource? { didSet { noticeCount += 1 } }
    private(set) var noticeCount = 0
    var keptRows: [MenuCommandName: MenuCommandMatch] = [:]
    var keptCheck: KeptCommandCheck?

    var runID: UUID? {
        run?.id
    }

    var sentText: LocalizedStringResource? {
        sent.map { "Sent to the Mac: \($0.title)" }
    }

    mutating func ran(_ command: MenuCommandName) {
        let others = recent.filter { $0 != command }
        let kept = others.filter { $0.app == command.app }.prefix(Self.mostRecent - 1)
        recent = [command] + others.filter { $0.app != command.app || kept.contains($0) }
        sent = command
        pressCount += 1
    }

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

    var canUseMenuCommands: Bool {
        isEffectiveInputEnabled && blockOfTheWholeMac == nil && isMenuSearchKnownToMac
    }

    var isMenuSearchKnownToMac: Bool {
        negotiatedProtocolFeatures?.contains(.menuCommands) == true
    }

    var keptCommandsOfFrontApp: [MenuCommandName] {
        guard let app = frontmostAppBundleID, isMenuSearchKnownToMac else {
            return []
        }
        return shortcutKeys.keys(in: .app(app)).compactMap {
            if case let .command(command) = $0 { command } else { nil }
        }
    }

    var recentCommandsOfFrontApp: [MenuCommandName] {
        guard let app = frontmostAppBundleID, isMenuSearchKnownToMac else {
            return []
        }
        let kept = keptCommandsOfFrontApp
        return menus.recent.filter { $0.app == app && !kept.contains($0) }
    }

    var startCommandsOfFrontApp: [MenuCommandName] {
        keptCommandsOfFrontApp + recentCommandsOfFrontApp
    }

    func keptRow(_ command: MenuCommandName) -> MenuCommandMatch {
        let answer = menus.keptRows[command]
        return MenuCommandMatch(
            command: command,
            isAvailable: canUseMenuCommands && answer?.isAvailable != false,
            shortcut: answer?.shortcut
        )
    }

    func openMenuSearch() {
        firstScreen.now = clock()
        forgetFailedRouteTests()
        productivity.menus.isSheetPresented = true
        searchMenus()
    }

    func closeMenuSearch() {
        clearCompanion()
        productivity.menuSearchTask?.cancel()
        productivity.menus.isSheetPresented = false
        productivity.menus.word = ""
        productivity.menus.keptRows = [:]
        productivity.menus.keptCheck = nil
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
        productivity.menus.keptCheck = nil
        guard let text = menus.searchText, canUseMenuCommands else {
            forgetMenuAnswer()
            checkKeptCommands(startCommandsOfFrontApp)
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

    private func checkKeptCommands(_ commands: [MenuCommandName]) {
        guard menus.isSheetPresented, canUseMenuCommands, let command = commands.first else {
            return
        }
        let rest = Array(commands.dropFirst())
        guard let text = try? MenuSearchText(command.fullPath) else {
            checkKeptCommands(rest)
            return
        }
        let id = UUID()
        productivity.menus.keptCheck = KeptCommandCheck(id: id, command: command, rest: rest)
        productivity.menuSearchTask = Task { @MainActor [weak self] in
            await self?.sendControlMessage(.searchMenuCommands(requestID: id, text: text))
        }
    }

    private func finishKeptCheck(_ check: KeptCommandCheck, outcome: MenuSearchOutcome) {
        let rows = if case let .found(matches) = outcome { matches.rows } else { [MenuCommandMatch]() }
        productivity.menus.keptCheck = nil
        productivity.menus.keptRows[check.command] = rows.first { $0.command == check.command }
        checkKeptCommands(check.rest)
    }

    func handleIncomingMenuSearchAnswer(requestID: UUID, outcome: MenuSearchOutcome) {
        if let check = menus.keptCheck, check.id == requestID {
            finishKeptCheck(check, outcome: outcome)
            return
        }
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
        guard !asksForTheDropFirst() else {
            return
        }
        finishPhoneText()
        guard canUseMenuCommands, let revision = readyInputSurfaceRevision else {
            showMenuRefusal()
            return
        }
        let id = UUID()
        let blockCount = screenState.blockCount
        productivity.menus.run = MenuRun(id: id, command: command)
        dismissMenuNotice()
        await endHoldBeforeACommand()
        let isSent = await sendControlMessage(
            .runMenuCommand(requestID: id, surfaceRevision: revision, command),
            while: { [weak self] in self?.isMenuRunWanted(id, sinceBlock: blockCount) == true }
        )
        guard isSent else {
            if menus.runID == id {
                productivity.menus.run = nil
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
        guard let run = menus.run, run.id == requestID else {
            return
        }
        productivity.menus.run = nil
        switch outcome {
        case .pressed:
            productivity.menus.ran(run.command)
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
            showMenuNotice(Self.menuRunNotice(for: .notReady))
        }
    }

    @discardableResult
    func asksForTheDropFirst() -> Bool {
        guard dragLock == .locked else {
            return false
        }
        showMenuNotice("Tap to drop the item first, then try again.")
        return true
    }

    private func showMenuNotice(_ notice: LocalizedStringResource) {
        productivity.menus.sent = nil
        productivity.menus.notice = notice
    }

    func dismissMenuNotice() {
        productivity.menus.sent = nil
        productivity.menus.notice = nil
    }

    func isKept(_ command: MenuCommandName) -> Bool {
        shortcutKeys.keys(in: .app(command.app)).contains(.command(command))
    }

    func setKept(_ isKept: Bool, _ command: MenuCommandName) {
        changeShortcutKeys { keys in
            if isKept {
                keys.add(.command(command), to: .app(command.app))
            } else {
                keys.remove(.command(command), from: .app(command.app))
            }
        }
        if isKept {
            setShortcutBarVisible(true)
        }
    }

    func clearMenuState() {
        productivity.menuSearchTask?.cancel()
        productivity.menus = ClientMenuState()
        productivity.shortcutEditor = nil
    }

    func applyMacAppControl(_ message: ControlMessage) {
        switch message {
        case let .menuSearchAnswer(requestID, outcome):
            handleIncomingMenuSearchAnswer(requestID: requestID, outcome: outcome)
        case let .menuRunResult(requestID, outcome):
            handleIncomingMenuRunResult(requestID: requestID, outcome: outcome)
        default:
            applyJobControl(message)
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
        case .accessNeeded: "Vetro cannot control this app. Open Vetro on the Mac and allow control of all apps."
        case .notResponding: "The Mac app does not respond."
        }
    }
}
