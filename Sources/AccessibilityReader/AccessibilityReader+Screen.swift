import AskEngine
import CoreGraphics
import CoreProtocol
import Foundation

private struct CachedScanContext {
    let startRoot: ScreenCache.RootSignature?
    let startedAt: ContinuousClock.Instant
    let startIdle: Duration?
    let hasQuestion: Bool
}

private struct QueuedScreenPart {
    let element: AccessibilityElement
    let isInWebPage: Bool
    let ancestors: [String]
}

public extension AccessibilityReader {
    private static let screenBudget = Duration.milliseconds(1500)
    private static let mostScreenParts = 1500
    private static let mostUnnamedButtons = 8

    func readScreen(
        _ front: FrontApp, includeUnnamedButtons: Bool = false, includeWindowTitle: Bool = false
    ) -> ScreenAnswer {
        readScreen(
            front,
            includeUnnamedButtons: includeUnnamedButtons,
            includeWindowTitle: includeWindowTitle,
            useCache: false
        )
    }

    func readScreenCached(
        _ front: FrontApp, includeUnnamedButtons: Bool = false, includeWindowTitle: Bool = false
    ) -> ScreenAnswer {
        readScreen(
            front,
            includeUnnamedButtons: includeUnnamedButtons,
            includeWindowTitle: includeWindowTitle,
            useCache: true
        )
    }

    func focusedWindow(in front: FrontApp) -> AccessibilityElement? {
        guard !Task.isCancelled, front.canAsk else { return nil }
        return try? port.focusedWindow(of: front.processID)
    }

    private func readScreen(
        _ front: FrontApp, includeUnnamedButtons: Bool, includeWindowTitle: Bool, useCache: Bool
    ) -> ScreenAnswer {
        guard !Task.isCancelled else { return .refused(.stopped) }
        guard front.canAsk else { return .refused(.protectedApp) }
        do {
            guard let window = try port.focusedWindow(of: front.processID) else {
                screenCache.invalidate()
                return .refused(.noWindow)
            }
            let scanStartedAt = port.now
            let startIdleAge = inputIdleAge()
            let deadline = scanStartedAt + Self.screenBudget
            let question = try port.openQuestion(over: window, of: front.processID, until: deadline)
            let key = ScreenCache.Key(
                processID: front.processID,
                bundleID: front.app.bundleID.value,
                includeUnnamedButtons: includeUnnamedButtons,
                includeWindowTitle: includeWindowTitle
            )
            let startRoot = question == nil ? rootSignature(of: window) : nil
            let lookupNow = port.now
            let lookupIdleAge = inputIdleAge()
            let inputDuringValidation = Self.hadInput(
                startIdle: startIdleAge, endIdle: lookupIdleAge, elapsed: scanStartedAt.duration(to: lookupNow)
            )
            if useCache, !inputDuringValidation, let startRoot,
               let cached = screenCache.lookup(
                   key: key, root: startRoot, now: lookupNow, inputIdleAge: lookupIdleAge
               ) {
                return .read(cached)
            }
            if inputDuringValidation { screenCache.invalidate() }
            let look = try readControls(
                in: window,
                question: question,
                front,
                until: deadline,
                include: (buttons: includeUnnamedButtons, title: includeWindowTitle)
            )
            storeCachedLook(
                look,
                key: key,
                window: window,
                front: front,
                scan: CachedScanContext(
                    startRoot: startRoot,
                    startedAt: scanStartedAt,
                    startIdle: startIdleAge,
                    hasQuestion: question != nil
                )
            )
            return .read(look)
        } catch {
            screenCache.invalidate()
            return .refused(
                error == .notAllowed ? .blocked(.accessibilityMissing) : error == .gone ? .noWindow :
                    .failed
            )
        }
    }

    private func rootSignature(of window: AccessibilityElement) -> ScreenCache.RootSignature? {
        guard let root = try? port.screenPart(window) else { return nil }
        return ScreenCache.RootSignature(window: window, title: root.title, frame: root.frame, children: root.children)
    }

    private static func hadInput(startIdle: Duration?, endIdle: Duration?, elapsed: Duration) -> Bool {
        if let endIdle, endIdle <= elapsed { return true }
        if let startIdle, let endIdle, endIdle < startIdle { return true }
        return false
    }

    private func storeCachedLook(
        _ look: ScreenLook,
        key: ScreenCache.Key,
        window: AccessibilityElement,
        front: FrontApp,
        scan: CachedScanContext
    ) {
        let scanDuration = scan.startedAt.duration(to: port.now)
        let inputDuringScan = Self.hadInput(startIdle: scan.startIdle, endIdle: inputIdleAge(), elapsed: scanDuration)
        guard !scan.hasQuestion, !inputDuringScan, let startRoot = scan.startRoot,
              (try? port.focusedWindow(of: front.processID)) == window,
              rootSignature(of: window) == startRoot
        else {
            screenCache.invalidate()
            return
        }
        screenCache.store(look, key: key, root: startRoot, at: scan.startedAt)
    }

    func isVisible(_ button: UnnamedButton, in look: ScreenLook, while allowed: @Sendable () -> Bool) -> Bool {
        guard allowed(), look.unnamedButtons.contains(where: { $0.part == button.part }) else { return false }
        let check = PreparedAsk(part: button.part, look: look, action: .press, port: port)
        return check.refusal(while: allowed) == nil && allowed()
    }

    func fieldEditState(of element: AccessibilityElement, in front: FrontApp) -> FieldEditState? {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true else { return nil }
        return try? port.fieldEditState(of: element)
    }

    func switchState(of element: AccessibilityElement, in front: FrontApp) -> Bool? {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true,
              let part = try? port.screenPart(element) else { return nil }
        switch part.number {
        case 0: return false
        case 1: return true
        default: return nil
        }
    }

    nonisolated func immediateSwitchState(
        at point: CGPoint, in front: FrontApp
    ) -> (element: AccessibilityElement, isOn: Bool)? {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true,
              var current = try? port.element(at: point) else { return nil }
        for _ in 0 ..< 3 {
            guard let part = try? port.windowPart(current) else { return nil }
            if part.role == "AXCheckBox" || part.role == "AXSwitch" {
                switch part.number {
                case 0: return (current, false)
                case 1: return (current, true)
                default: return nil
                }
            }
            guard let parent = try? port.parent(of: current) else { return nil }
            current = parent
        }
        return nil
    }

    func selectedFileURLs(in front: FrontApp) -> SelectedFilesResult {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true else { return .files([]) }
        return (try? port.selectedFileURLs(in: front.processID)) ?? .files([])
    }

    func prepare(_ step: AskStep, on control: ScreenControl, of look: ScreenLook) -> AskPreparation {
        prepare(step.action, on: control, of: look)
    }

    func prepare(_ action: AskAction, on control: ScreenControl, of look: ScreenLook) -> AskPreparation {
        guard look.parts.indices.contains(control.id), look.reading.controls.contains(control) else {
            return .refused(.changed)
        }
        let press = PreparedAsk(part: look.parts[control.id], look: look, action: action, port: port)
        return press.refusal().map(AskPreparation.refused) ?? .ready(press)
    }

    private func readPart(
        _ element: AccessibilityElement, isQuestion: Bool, silent: inout Bool
    ) throws(AccessibilityFailure) -> ScreenPart? {
        do {
            return try port.screenPart(element)
        } catch .gone {
            return nil
        } catch .noAnswer where !isQuestion {
            silent = true
            return nil
        } catch {
            throw error
        }
    }

    private func readControls(
        in window: AccessibilityElement,
        question: WindowPart?,
        _ front: FrontApp,
        until deadline: ContinuousClock.Instant,
        include: (buttons: Bool, title: Bool)
    ) throws(AccessibilityFailure) -> ScreenLook {
        var buttons: [UnnamedButton] = []
        var waiting = [QueuedScreenPart(element: question?.element ?? window, isInWebPage: false, ancestors: [])]
        var parts: [ScreenPart] = []
        var ancestorRoles: [[String]] = []
        var reference: ScreenLook.WindowReference?
        var windowFrame: CGRect?
        var controls: [ScreenControl] = []
        var questionParts = ScreenQuestion()
        var index = 0
        var hasSilentPart = false
        let browser = front.opensWebPages
        var containsPage = false
        while index < waiting.count, index < Self.mostScreenParts, port.now < deadline, !Task.isCancelled {
            let entry = waiting[index]
            index += 1
            guard let part = try readPart(entry.element, isQuestion: question != nil, silent: &hasSilentPart)
            else { continue }
            if entry.element == window {
                if let frame = part.frame, frame.width > 0, frame.height > 0 { windowFrame = frame }
                if include.title, question == nil, part.title.isEmpty || part.windowTitle != nil {
                    reference = .init(process: front.processID, element: window, title: part.windowTitle)
                }
            }
            if let control = ScreenRules.control(
                part, id: parts.count, isInBrowser: browser, isMadeByPage: entry.isInWebPage
            ) {
                controls.append(control)
                parts.append(part)
                ancestorRoles.append(entry.ancestors)
            } else if include.buttons, question == nil, !browser, !containsPage,
                      buttons.count <= Self.mostUnnamedButtons, let button = UnnamedButton(part) {
                buttons.append(button)
            }
            if question != nil { try note(part, in: &questionParts) }
            enqueueChildren(of: part, from: entry, containsPage: &containsPage, waiting: &waiting)
        }
        let isComplete = index == waiting.count && !hasSilentPart
        guard question == nil || isComplete else { throw .noAnswer }
        let reading = ScreenReading(
            app: front.app,
            controls: controls,
            isQuestion: question != nil,
            hasWebContent: browser || containsPage,
            isComplete: isComplete
        )
        let visible = isComplete && !reading.hasWebContent && buttons.count <= Self.mostUnnamedButtons
        return ScreenLook(
            unnamedButtons: visible ? buttons : [],
            reading: reading,
            containsPage: containsPage,
            window: reference,
            processID: front.processID,
            focusedWindow: window,
            parts: parts,
            ancestorRoles: ancestorRoles,
            windowFrame: windowFrame,
            question: question?.element,
            questionParts: questionParts
        )
    }

    private func enqueueChildren(
        of part: ScreenPart,
        from entry: QueuedScreenPart,
        containsPage: inout Bool,
        waiting: inout [QueuedScreenPart]
    ) {
        guard ScreenRules.hasParts(part) else { return }
        let isInWebPage = entry.isInWebPage || part.role == ScreenRules.webArea
        containsPage = containsPage || isInWebPage
        let next = part.role.isEmpty ? entry.ancestors : Array((entry.ancestors + [part.role]).suffix(6))
        waiting += part.children.map {
            QueuedScreenPart(element: $0, isInWebPage: isInWebPage, ancestors: next)
        }
    }

    func explanation(
        of control: ScreenControl, in look: ScreenLook, while allowed: @Sendable () -> Bool
    ) -> String? {
        guard allowed(), look.reading.isComplete, !look.reading.isQuestion, !look.reading.hasWebContent,
              control.kind != .field, look.reading.controls.contains(control), look.parts.indices.contains(control.id)
        else { return nil }
        let part = look.parts[control.id]
        let check = PreparedAsk(part: part, look: look, action: .press, port: port)
        guard check.localRefusal(while: allowed) == nil else { return nil }
        let help = try? port.helpText(part.element)
        guard check.localRefusal(while: allowed) == nil, allowed() else { return nil }
        for text in [help, part.help].compactMap(\.self) where text.utf8.count <= JobWireLimits.maxMessageBytes {
            let hint = JobText(text, maxBytes: JobWireLimits.maxMessageBytes)
            if !hint.isCut, !hint.value.isEmpty, hint.value != control.name { return hint.value }
        }
        return nil
    }

    private func note(_ part: ScreenPart, in question: inout ScreenQuestion) throws(AccessibilityFailure) {
        if part.role == WindowRules.staticText {
            let text = try port.text(of: part.element) ?? part.title
            question.texts.append(ScreenText(element: part.element, text: text))
        } else if ScreenRules.hasWords(part) {
            question.parts.append(part.withoutState)
        }
    }
}

extension AccessibilityPort {
    func openQuestion(
        over window: AccessibilityElement,
        of processID: Int32,
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool = { true }
    ) throws(AccessibilityFailure) -> WindowPart? {
        let root = try windowPart(window)
        let above = try topQuestion(over: root, of: processID, until: deadline, while: isStillRight)
        return above?.part ?? (WindowRules.isQuestion(root) ? root : nil)
    }
}

public enum AskPreparation: Sendable {
    case ready(PreparedAsk)
    case refused(AskEnd)
}

public struct PreparedAsk: Sendable {
    let part: ScreenPart
    let look: ScreenLook
    let action: AskAction
    let port: any AccessibilityPort

    public func refusal(while isStillRight: () -> Bool = { true }) -> AskEnd? {
        let deadline = port.now + AccessibilityReader.lastLookBudget
        do {
            guard try port.screenPart(part.element) == part, let frame = part.frame else {
                return .changed
            }
            for earlier in look.questionParts.parts {
                if let end = endOfTheLook(until: deadline, while: isStillRight) {
                    return end
                }
                guard try port.screenPart(earlier.element).withoutState == earlier else {
                    return .changed
                }
            }
            for text in look.questionParts.texts {
                if let end = endOfTheLook(until: deadline, while: isStillRight) {
                    return end
                }
                guard try words(of: text.element) == text.text else {
                    return .changed
                }
            }
            guard try question(until: deadline, while: isStillRight) == look.question else {
                return .changed
            }
            let point = CGPoint(x: frame.midX, y: frame.midY)
            return try port.isOnTop(part.element, at: point, until: deadline) ? nil : .notInPicture
        } catch {
            return error == .gone ? .changed : isStillRight() ? .failed : .stopped
        }
    }

    public func localRefusal(while allowed: () -> Bool) -> AskEnd? {
        guard allowed(), (try? port.isFrontmost(look.processID)) == true,
              matchesFocusedWindow() else { return .changed }
        if let end = refusal(while: allowed) { return end }
        return (try? port.isFrontmost(look.processID)) == true && matchesFocusedWindow() ? nil : .changed
    }

    private func matchesFocusedWindow() -> Bool {
        guard let window = look.window else { return true }
        return (try? port.focusedWindow(of: look.processID)) == window.element
    }

    public var center: CGPoint? {
        part.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    public func perform() -> AskEnd {
        do {
            if case let .type(text) = action {
                guard matchesFocusedWindow() else { return .changed }
                try port.append(text, to: part.element)
                guard matchesFocusedWindow() else { return .changed }
            } else {
                try port.press(part.element)
                if let expected = expectedSwitch, !matchesSwitch(expected) { return .unconfirmed }
            }
            return .done
        } catch {
            return error == .noAnswer ? .unconfirmed : .failed
        }
    }

    public func confirmSwitch(_ result: AskEnd, while allowed: @Sendable () -> Bool) async -> AskEnd {
        guard result == .unconfirmed, let expected = expectedSwitch else { return result }
        for delay in [50, 100, 200] {
            guard allowed(), await (try? Task.sleep(for: .milliseconds(delay))) != nil,
                  allowed(), (try? port.isFrontmost(look.processID)) == true else { break }
            if matchesSwitch(expected), allowed() { return .done }
        }
        return .unconfirmed
    }

    private var expectedSwitch: Double? {
        switch action {
        case .turnOn: 1
        case .turnOff: 0
        case .press, .type: nil
        }
    }

    private func matchesSwitch(_ expected: Double) -> Bool {
        guard let current = try? port.screenPart(part.element) else { return false }
        return current.withoutState == part.withoutState && current.number == expected
    }

    private func question(
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        guard let window = try port.focusedWindow(of: look.processID), window == look.focusedWindow else {
            throw .gone
        }
        if let reference = look.window {
            let root = try port.screenPart(window)
            guard root.title.isEmpty || root.windowTitle != nil,
                  root.windowTitle == reference.title else { throw .gone }
        }
        return try port.openQuestion(over: window, of: look.processID, until: deadline, while: isStillRight)?.element
    }

    private func words(of label: AccessibilityElement) throws(AccessibilityFailure) -> String {
        if let text = try port.text(of: label) {
            return text
        }
        return try port.screenPart(label).title
    }

    private func endOfTheLook(until deadline: ContinuousClock.Instant, while isStillRight: () -> Bool) -> AskEnd? {
        isStillRight() ? port.now < deadline ? nil : .failed : .stopped
    }
}

extension AccessibilityPort {
    func isOnTop(
        _ element: AccessibilityElement,
        at point: CGPoint,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> Bool {
        guard let top = try self.element(at: point) else {
            return false
        }
        var next: AccessibilityElement? = top
        for _ in 0 ..< 20 {
            guard let current = next else {
                return false
            }
            if current == element {
                return true
            }
            guard now < deadline else {
                throw .noAnswer
            }
            next = try parent(of: current)
        }
        return false
    }
}
