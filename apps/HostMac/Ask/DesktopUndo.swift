import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopAsk {
    private func noteUndoByHand() {
        clearSpokenOrigin()
        talk.isPhoneRequest = false
    }

    func isSingleSessionUndo(_ said: String) -> Bool {
        let plain = FollowUp.withoutOpening(said)
        guard SpokenEntry(plain)?.isDefinite != true else { return false }
        let plannedSteps = try? DesktopPlan.make(plain).steps
        return plannedSteps.map { $0.count == 1 && FollowUp.isSessionUndo($0[0].value) }
            ?? FollowUp.isSessionUndo(plain)
    }

    private struct UndoStepContext {
        let entry: UndoLedger.Entry
        let target: DesktopTalk.UndoTarget
        let front: FrontApp
        let halts: Int
        let trusted: Bool
    }

    func recordUndo(
        _ action: AskAction,
        on control: ScreenControl,
        look: ScreenLook,
        in front: FrontApp,
        on mac: HostSessionController
    ) async {
        guard !talk.isUndoing, let element = look.element(for: control) else { return }
        let app = front.app
        let place = UndoLedger.Place(app: app.name, bundleID: app.bundleID.value, windowTitle: look.windowTitle)
        switch action {
        case .turnOn:
            talk.recordUndoEntry(
                .toggle(place, control: control.name, wasOn: false),
                target: .toggle(window: look.window, element: element, controlName: control.name, expectedOn: true),
                on: mac
            )
        case .turnOff:
            talk.recordUndoEntry(
                .toggle(place, control: control.name, wasOn: true),
                target: .toggle(window: look.window, element: element, controlName: control.name, expectedOn: false),
                on: mac
            )
        case let .type(text):
            let halts = talk.halts
            guard let state = await mac.accessibilityReader.fieldEditState(of: element, in: front),
                  state.isFocused, talk.halts == halts, mac.ask.isOn, mac.currentInputBlock == nil, !talk.isUndoing
            else { return }
            let target = DesktopTalk.TextUndoTarget(
                window: look.window,
                element: element,
                fieldName: control.name,
                expectedState: state,
                editEpoch: talk.currentTextEditEpoch
            )
            talk.recordUndoEntry(
                .textAppend(place, field: control.name, text: text),
                target: .textAppend(target),
                on: mac
            )
        case .press:
            break
        }
    }

    func undoLastAction(
        on mac: HostSessionController,
        hand: DesktopHand? = nil,
        trusted: Bool? = nil,
        spoken: String? = nil
    ) async {
        if let hand, hand.source == .program {
            talk.notice = .notByHand
            return
        }
        guard !mac.ask.services.assistant.showOnly else {
            talk.notice = .missed(DesktopPreferences.noWayBack)
            return
        }
        if spoken != nil { words = "" }
        let isTrusted = trusted ?? (hand?.source != .program)
        if case let .window(move, true) = phase, remaining.isEmpty {
            if hand != nil { noteUndoByHand() }
            await undoActiveWindowMove(move, on: mac, trusted: isTrusted, byHand: hand?.source == .hardware)
            return
        }
        guard !isBusy, remaining.isEmpty, let front = availableTarget(on: mac) else { return }
        guard let latest = talk.peekUndoTarget() else {
            talk.notice = .missed("There is nothing left to undo in this session.")
            return
        }
        if hand != nil { noteUndoByHand() }
        if let spoken {
            talk.conversation.hear(spoken, as: "Undo last step", in: front.app.name, at: .now)
            talk.watchSecurityBoundaries(on: mac)
        }
        let context = UndoStepContext(
            entry: latest.entry, target: latest.target, front: front, halts: talk.halts, trusted: isTrusted
        )
        await dispatchUndo(context, on: mac)
        if phase == .idle { talk.conversation.end(.missed) }
    }

    private func dispatchUndo(_ context: UndoStepContext, on mac: HostSessionController) async {
        switch context.target {
        case let .windowMove(move):
            await startUndoWindow(move, from: context.front, on: mac, trusted: context.trusted)
        case .appSwitch:
            await startUndoAppSwitch(context.entry, from: context.front, on: mac, trusted: context.trusted)
        case .scroll:
            await startUndoScroll(context, on: mac)
        case .toggle:
            await startUndoToggle(context, on: mac)
        case .textAppend:
            await startUndoText(context, on: mac)
        }
    }

    private func canContinueUndo(
        _ current: Request, halts: Int, entry: UndoLedger.Entry, on mac: HostSessionController
    ) -> Bool {
        canContinue(current, on: mac) && talk.halts == halts && talk.undo.latest == entry
    }

    private func abandonUndo(_ message: String, discard: Bool) {
        if discard { talk.discardUndoEntry() }
        reset()
        talk.notice = .missed(message)
    }

    private func undoActiveWindowMove(
        _ move: PreparedWindowMove, on mac: HostSessionController, trusted: Bool, byHand: Bool
    ) async {
        let matchesTop: Bool = {
            guard case let .windowMove(top)? = talk.peekUndoTarget()?.target else { return false }
            return top == move
        }()
        talk.isUndoing = true
        talk.pendingUndoCommit = matchesTop
        talk.isTrusted = trusted
        if runsUnasked(on: mac) || byHand {
            await placeWindow(move, restore: true, on: mac)
        }
    }

    private func startUndoWindow(
        _ move: PreparedWindowMove, from front: FrontApp, on mac: HostSessionController, trusted: Bool
    ) async {
        let valid = refusal(for: front, on: mac, until: .now + .seconds(1)) == nil
            && move.areas == mac.windows.displays.areas()
            && move.isCurrent(restoring: true)
        guard valid else {
            talk.discardUndoEntry()
            talk.notice = .missed("That window moved or closed, so Vetro can’t undo it.")
            return
        }
        beginLinked(Request(front, words: "Put it back"), on: mac, preservingVoiceOrigin: true)
        talk.isUndoing = true
        talk.pendingUndoCommit = true
        talk.isTrusted = trusted
        phase = .window(move, restore: true)
        await takeBack(on: mac)
    }

    private func startUndoAppSwitch(
        _ entry: UndoLedger.Entry, from front: FrontApp, on mac: HostSessionController, trusted: Bool
    ) async {
        guard case let .appSwitch(from, to) = entry,
              front.app.bundleID.value == to.bundleID else {
            talk.discardUndoEntry()
            talk.notice = .missed("The front app changed, so Vetro can’t undo that app switch.")
            return
        }
        mode = .review
        words = "Launch “\(from.app)”"
        talk.isUndoing = true
        talk.pendingUndoCommit = true
        await find(on: mac, trusted: trusted, isTyped: false)
    }

    private func startUndoScroll(_ context: UndoStepContext, on mac: HostSessionController) async {
        guard case let .scroll(window, start, expectedTarget) = context.target,
              context.front.app.bundleID.value == context.entry.bundleID else {
            talk.discardUndoEntry()
            talk.notice = .missed("The front app changed, so Vetro can’t undo that scroll.")
            return
        }
        let next = Request(context.front, words: "Undo scroll")
        beginLinked(next, on: mac, preservingVoiceOrigin: true)
        phase = .looking
        let scan = await mac.accessibilityReader.inspectWindow(
            context.front, readingText: false, while: next.permission(on: mac)
        )
        guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return }
        guard let scan, window == nil || scan.windowElement == window,
              let scroll = scan.scroll(to: start, from: expectedTarget) else {
            abandonUndo("That window or scroll position changed, so Vetro can’t undo it.", discard: true)
            return
        }
        next.scroll = scroll
        talk.isUndoing = true
        talk.pendingUndoCommit = true
        talk.isTrusted = context.trusted
        phase = .scroll(scroll.start, scroll.target)
        await proceed(on: mac)
    }

    private func startUndoToggle(_ context: UndoStepContext, on mac: HostSessionController) async {
        guard case let .toggle(window, element, controlName, expectedOn) = context.target,
              context.front.app.bundleID.value == context.entry.bundleID else {
            talk.discardUndoEntry()
            talk.notice = .missed("The front app changed, so Vetro can’t undo that switch.")
            return
        }
        let next = Request(context.front, words: "Turn \(expectedOn ? "off" : "on") \(controlName)")
        beginLinked(next, on: mac, preservingVoiceOrigin: true)
        phase = .looking
        let answer = await mac.accessibilityReader.readScreen(context.front, includeWindowTitle: true)
        guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return }
        guard case let .read(look) = answer, look.window == window else {
            abandonUndo("That window changed, so Vetro can’t undo that switch.", discard: true)
            return
        }
        guard let control = look.control(withElement: element),
              control.kind == .onOffSwitch, control.name == controlName, control.isOn == expectedOn else {
            abandonUndo("That switch changed, so Vetro can’t undo it.", discard: true)
            return
        }
        next.look = look
        talk.isUndoing = true
        talk.pendingUndoCommit = true
        talk.isTrusted = context.trusted
        phase = .review(control, expectedOn ? .turnOff : .turnOn, .exactName)
        await proceed(on: mac)
    }

    private func startUndoText(_ context: UndoStepContext, on mac: HostSessionController) async {
        guard case let .textAppend(saved) = context.target,
              context.front.app.bundleID.value == context.entry.bundleID else {
            talk.discardUndoEntry()
            talk.notice = .missed("The front app changed, so Vetro can’t undo the typed text.")
            return
        }
        guard talk.currentTextEditEpoch == saved.editEpoch else {
            talk.discardUndoEntry()
            talk.notice = .missed("That field was edited afterward, so Vetro can’t undo the typed text.")
            return
        }
        let next = Request(context.front, words: "Menu Undo")
        beginLinked(next, on: mac, preservingVoiceOrigin: true)
        phase = .looking
        let answer = await mac.accessibilityReader.readScreen(context.front, includeWindowTitle: true)
        guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return }
        guard case let .read(look) = answer, look.window == saved.window,
              let field = look.control(withElement: saved.element),
              field.kind == .field, field.name == saved.fieldName else {
            abandonUndo("That window or field changed, so Vetro can’t undo the typed text.", discard: true)
            return
        }
        let currentState = await mac.accessibilityReader.fieldEditState(of: saved.element, in: context.front)
        guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return }
        guard talk.currentTextEditEpoch == saved.editEpoch, currentState == saved.expectedState else {
            abandonUndo("That field changed, so Vetro can’t confirm that Undo still matches its edit.", discard: true)
            return
        }
        next.look = look
        let counter = talk.textEditCounter
        let expectedEpoch = saved.editEpoch
        let fieldGuard = PreparedPress.FieldGuard(
            element: saved.element,
            state: saved.expectedState,
            isUnedited: { counter.value == expectedEpoch }
        )
        guard let found = await findUndoMenu(for: next, fieldGuard: fieldGuard, context: context, on: mac) else {
            return
        }
        next.menu = found.press
        talk.isUndoing = true
        talk.pendingUndoCommit = true
        talk.isTrusted = false
        phase = .menuReview(found.row)
    }

    private func findUndoMenu(
        for next: Request,
        fieldGuard: PreparedPress.FieldGuard,
        context: UndoStepContext,
        on mac: HostSessionController
    ) async -> (row: MenuCommandMatch, press: PreparedPress)? {
        for term in Self.undoSearchTerms(for: mac.ask.services.preferences.locale) {
            guard let query = try? MenuSearchText(term) else { continue }
            let found = await next.lookup(query, exact: false, on: mac)
            guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return nil }
            guard case let .matches(matches) = found, let row = Self.matchingUndoMenu(in: matches.rows) else {
                continue
            }
            let prepared = await mac.accessibilityReader.prepare(
                row.command,
                in: context.front,
                requiringShortcut: row.shortcut,
                requiringField: fieldGuard
            )
            guard canContinueUndo(next, halts: context.halts, entry: context.entry, on: mac) else { return nil }
            switch prepared {
            case let .ready(press):
                return (row, press)
            case let .refused(reason):
                abandonUndo("That Undo menu command is no longer ready.", discard: Self.isStaleUndoRefusal(reason))
                return nil
            }
        }
        abandonUndo("No unique Undo menu command is available in this window.", discard: false)
        return nil
    }

    static func isStaleUndoRefusal(_ outcome: MenuRunOutcome) -> Bool {
        outcome == .commandNotFound || outcome == .appNotInFront
    }

    private static let localizedUndoTerms: [(language: String, terms: [String])] = [
        ("en", ["Undo"]),
        ("de", ["Widerrufen", "Rückgängig"]),
        ("fr", ["Annuler"]),
        ("es", ["Deshacer"]),
        ("it", ["Annulla"]),
        ("pt", ["Desfazer"]),
        ("ja", ["取り消"]),
        ("ko", ["실행 취소"]),
        ("zh", ["撤销", "還原"]),
        ("ru", ["Отменить"])
    ]

    static func undoSearchTerms(for locale: Locale) -> [String] {
        let code = locale.language.languageCode?.identifier.lowercased() ?? "en"
        var ordered: [String] = []
        let push: ([String]) -> Void = { terms in
            for term in terms where !ordered.contains(term) { ordered.append(term) }
        }
        if let preferred = localizedUndoTerms.first(where: { $0.language == code }) { push(preferred.terms) }
        if let english = localizedUndoTerms.first(where: { $0.language == "en" }) { push(english.terms) }
        for entry in localizedUndoTerms { push(entry.terms) }
        return ordered
    }

    func isPendingTextUndoValid(
        in front: FrontApp, look: ScreenLook?, on mac: HostSessionController
    ) async -> Bool {
        guard case let .textAppend(saved)? = talk.peekUndoTarget()?.target else {
            return true
        }
        guard talk.currentTextEditEpoch == saved.editEpoch,
              let look, look.window == saved.window,
              let field = look.control(withElement: saved.element),
              field.kind == .field, field.name == saved.fieldName else { return false }
        let currentState = await mac.accessibilityReader.fieldEditState(of: saved.element, in: front)
        return talk.currentTextEditEpoch == saved.editEpoch && currentState == saved.expectedState
    }

    static func matchingUndoMenu(in rows: [MenuCommandMatch]) -> MenuCommandMatch? {
        let undoRows = rows.filter { row in
            row.isAvailable && !AskFinder.requiresManualMenu(row.command)
                && isEditUndoMenu(row)
        }
        return undoRows.count == 1 ? undoRows.first : nil
    }

    private static func isEditUndoMenu(_ row: MenuCommandMatch) -> Bool {
        guard row.command.path.count == 2,
              isEditMenu(row.command.path[0]),
              let shortcut = row.shortcut,
              shortcut.modifiers == .command,
              shortcut.key.lowercased() == "z"
        else { return false }
        return isUndoMenuTitle(row.command.title)
    }

    private static func isEditMenu(_ name: String) -> Bool {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let editMenus: Set = [
            "edit", "bearbeiten", "edition", "edicion", "modifica", "editar",
            "編集", "편집", "编辑", "編輯", "правка"
        ]
        return editMenus.contains(folded)
    }

    private static func isUndoMenuTitle(_ title: String) -> Bool {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["undo", "annuler", "deshacer", "annulla", "desfazer", "отменить", "widerrufen", "ruckgangig"]
        let cjkPrefixes = ["撤销", "還原"]
        let suffixes = ["widerrufen", "ruckgangig", "실행 취소"]
        let cjkSuffixes = ["取り消す", "取り消し", "取り消", "실행 취소"]
        return prefixes.contains { folded == $0 || folded.hasPrefix($0 + " ") }
            || cjkPrefixes.contains { folded == $0 || folded.hasPrefix($0) }
            || suffixes.contains { folded == $0 || folded.hasSuffix(" " + $0) }
            || cjkSuffixes.contains { folded == $0 || folded.hasSuffix($0) }
    }
}
