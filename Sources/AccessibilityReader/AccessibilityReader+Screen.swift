import AskEngine
import CoreGraphics
import CoreProtocol

public extension AccessibilityReader {
    private static let screenBudget = Duration.milliseconds(1500)
    private static let mostScreenParts = 1500

    func readScreen(_ front: FrontApp) -> ScreenAnswer {
        guard !front.isSystemPrompt, !ProtectedApps.neverAsked.contains(front.app.bundleID.value) else {
            return .refused(.protectedApp)
        }
        do {
            guard let window = try port.focusedWindow(of: front.processID) else {
                return .refused(.noWindow)
            }
            let deadline = port.now + Self.screenBudget
            let question = try openQuestion(over: window, of: front.processID, until: deadline)
            return try .read(readControls(in: window, question: question, front, until: deadline))
        } catch {
            return .refused(
                error == .notAllowed ? .blocked(.accessibilityMissing) : error == .gone ? .noWindow :
                    .failed
            )
        }
    }

    func prepare(_ step: AskStep, on control: ScreenControl, of look: ScreenLook) -> AskPreparation {
        guard look.parts.indices.contains(control.id) else {
            return .refused(.changed)
        }
        do {
            guard try currentQuestion(of: look.processID) == look.question else {
                return .refused(.changed)
            }
        } catch {
            return .refused(error == .gone ? .changed : .failed)
        }
        let press = PreparedAsk(
            part: look.parts[control.id],
            questionTexts: look.questionTexts,
            action: step.action,
            port: port
        )
        return press.refusal().map(AskPreparation.refused) ?? .ready(press)
    }

    private func currentQuestion(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        guard let window = try port.focusedWindow(of: processID) else {
            return nil
        }
        return try openQuestion(over: window, of: processID, until: port.now + Self.screenBudget)?.element
    }

    private func readControls(
        in window: AccessibilityElement,
        question: WindowPart?,
        _ front: FrontApp,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> ScreenLook {
        var waiting = [(element: question?.element ?? window, isInWebPage: false)]
        var parts: [ScreenPart] = []
        var controls: [ScreenControl] = []
        var texts: [ScreenText] = []
        var index = 0
        var hasSilentPart = false
        var hasWebContent = front.opensWebPages
        while index < waiting.count, index < Self.mostScreenParts, port.now < deadline, !Task.isCancelled {
            let next = waiting[index]
            index += 1
            let part: ScreenPart
            do {
                part = try port.screenPart(next.element)
            } catch .gone {
                continue
            } catch .noAnswer where question == nil {
                hasSilentPart = true
                continue
            } catch {
                throw error
            }
            let hasPageName = next.isInWebPage || front.opensWebPages && ScreenRules.isPageTab(part)
            if let control = ScreenRules.control(part, id: parts.count, isInWebPage: hasPageName) {
                controls.append(control)
                parts.append(part)
            } else if question != nil, part.role == WindowRules.staticText {
                try texts.append(ScreenText(element: next.element, text: port.text(of: next.element) ?? part.title))
            }
            if ScreenRules.hasParts(part) {
                let isInWebPage = next.isInWebPage || part.role == ScreenRules.webArea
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
            questionText: question.map { ([$0.title] + texts.map(\.text)).joined(separator: "\n") },
            canHideQuestion: !isComplete || hasWebContent || question != nil && texts
                .allSatisfy { $0.text.allSatisfy(\.isWhitespace) },
            isComplete: isComplete
        )
        return ScreenLook(
            reading: reading,
            processID: front.processID,
            parts: parts,
            question: question?.element,
            questionTexts: texts
        )
    }

    private func openQuestion(
        over window: AccessibilityElement,
        of processID: Int32,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> WindowPart? {
        let root = try port.windowPart(window)
        let level = try parts(root.children, until: deadline)
        let above = try question(over: root, level: level, windows: port.windows(of: processID), until: deadline)
        return above?.part ?? (WindowRules.isQuestion(root) ? root : nil)
    }
}

public enum AskPreparation: Sendable {
    case ready(PreparedAsk)
    case refused(AskEnd)
}

public struct PreparedAsk: Sendable {
    let part: ScreenPart
    let questionTexts: [ScreenText]
    let action: AskAction
    let port: any AccessibilityPort

    public func refusal() -> AskEnd? {
        do {
            guard try port.screenPart(part.element) == part, let frame = part.frame else {
                return .changed
            }
            for text in questionTexts where try (port.text(of: text.element) ?? text.text) != text.text {
                return .changed
            }
            return try isOnTop(at: CGPoint(x: frame.midX, y: frame.midY)) ? nil : .notInPicture
        } catch {
            return error == .gone ? .changed : .failed
        }
    }

    public var center: CGPoint? {
        part.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    public func perform() -> AskEnd {
        do {
            if case let .type(text) = action {
                try port.insert(text, into: part.element)
            } else {
                try port.press(part.element)
            }
            return .done
        } catch {
            return error == .noAnswer ? .unconfirmed : .failed
        }
    }

    private func isOnTop(at point: CGPoint) throws(AccessibilityFailure) -> Bool {
        guard let top = try port.element(at: point) else {
            return false
        }
        var next: AccessibilityElement? = top
        for _ in 0 ..< 20 {
            guard let current = next else {
                return false
            }
            if current == part.element {
                return true
            }
            next = try port.parent(of: current)
        }
        return false
    }
}
