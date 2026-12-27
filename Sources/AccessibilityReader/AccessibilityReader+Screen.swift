import AskEngine
import CoreGraphics
import CoreProtocol

public extension AccessibilityReader {
    private static let screenBudget = Duration.milliseconds(1500)
    private static let mostScreenParts = 1500
    private static let mostUnnamedButtons = 8

    func readScreen(_ front: FrontApp, includeUnnamedButtons: Bool = false) -> ScreenAnswer {
        guard !Task.isCancelled else {
            return .refused(.stopped)
        }
        guard !front.isSystemPrompt, !ProtectedApps.isNeverAsked(front.app.bundleID.value) else {
            return .refused(.protectedApp)
        }
        do {
            guard let window = try port.focusedWindow(of: front.processID) else {
                return .refused(.noWindow)
            }
            let deadline = port.now + Self.screenBudget
            let question = try port.openQuestion(over: window, of: front.processID, until: deadline)
            return try .read(readControls(
                in: window, question: question, front, until: deadline, includeUnnamedButtons: includeUnnamedButtons
            ))
        } catch {
            return .refused(
                error == .notAllowed ? .blocked(.accessibilityMissing) : error == .gone ? .noWindow :
                    .failed
            )
        }
    }

    func isVisible(_ button: UnnamedButton, in look: ScreenLook, while allowed: @Sendable () -> Bool) -> Bool {
        guard allowed(), look.unnamedButtons.contains(where: { $0.part == button.part }) else { return false }
        let check = PreparedAsk(part: button.part, look: look, action: .press, port: port)
        return check.refusal(while: allowed) == nil && allowed()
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

    private func readControls(
        in window: AccessibilityElement,
        question: WindowPart?,
        _ front: FrontApp,
        until deadline: ContinuousClock.Instant,
        includeUnnamedButtons: Bool
    ) throws(AccessibilityFailure) -> ScreenLook {
        var buttons: [UnnamedButton] = []
        var waiting = [(element: question?.element ?? window, isInWebPage: false)]
        var parts: [ScreenPart] = []
        var controls: [ScreenControl] = []
        var questionParts = ScreenQuestion()
        var index = 0
        var hasSilentPart = false
        let browser = front.opensWebPages
        var hasWebContent = browser
        while index < waiting.count, index < Self.mostScreenParts, port.now < deadline, !Task.isCancelled {
            let (element, page) = waiting[index]
            index += 1
            let part: ScreenPart
            do {
                part = try port.screenPart(element)
            } catch .gone {
                continue
            } catch .noAnswer where question == nil {
                hasSilentPart = true
                continue
            } catch {
                throw error
            }
            if let control = ScreenRules.control(part, id: parts.count, isInBrowser: browser, isMadeByPage: page) {
                controls.append(control)
                parts.append(part)
            } else if includeUnnamedButtons, question == nil, !hasWebContent,
                      buttons.count <= Self.mostUnnamedButtons, let button = UnnamedButton(part) {
                buttons.append(button)
            }
            if question != nil {
                try note(part, in: &questionParts)
            }
            if ScreenRules.hasParts(part) {
                let isInWebPage = page || part.role == ScreenRules.webArea
                hasWebContent = hasWebContent || isInWebPage
                waiting += part.children.map { ($0, isInWebPage) }
            }
        }
        let isComplete = index == waiting.count && !hasSilentPart
        guard question == nil || isComplete else {
            throw .noAnswer
        }
        let reading = ScreenReading(
            app: front.app,
            controls: controls,
            isQuestion: question != nil,
            hasWebContent: hasWebContent,
            isComplete: isComplete
        )
        return ScreenLook(
            unnamedButtons: isComplete && !hasWebContent && buttons.count <= Self.mostUnnamedButtons ? buttons : [],
            reading: reading,
            processID: front.processID,
            parts: parts,
            question: question?.element,
            questionParts: questionParts
        )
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

private extension AccessibilityPort {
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
        guard allowed(), (try? port.isFrontmost(look.processID)) == true else { return .changed }
        if let end = refusal(while: allowed) { return end }
        return (try? port.isFrontmost(look.processID)) == true ? nil : .changed
    }

    public var center: CGPoint? {
        part.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    public func perform() -> AskEnd {
        do {
            if case let .type(text) = action {
                try port.append(text, to: part.element)
            } else {
                try port.press(part.element)
            }
            return .done
        } catch {
            return error == .noAnswer ? .unconfirmed : .failed
        }
    }

    private func question(
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        guard let window = try port.focusedWindow(of: look.processID) else {
            return nil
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
