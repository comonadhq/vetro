import CoreProtocol

public struct FollowedWindow: Equatable, Sendable {
    let processID: Int32
    let element: AccessibilityElement
    let isProtected: Bool
}

public enum FollowStart: Equatable, Sendable {
    case following(FollowedWindow, JobLook)
    case refused(JobEnd)
}

public struct PreparedDialogPress: Sendable {
    let dialog: DialogLook
    let button: WindowPart
    let port: any AccessibilityPort

    public func refusal(while isStillRight: () -> Bool = { true }) -> JobAnswerResult? {
        do {
            for part in [dialog.root] + dialog.parts {
                guard isStillRight() else {
                    return .notReady
                }
                guard try port.questionPart(part.element) == part else {
                    return .dialogChanged
                }
            }
            return button.isEnabled ? nil : .buttonOff
        } catch {
            return error == .gone ? .dialogChanged : .failed
        }
    }

    public func perform() -> JobAnswerResult {
        do {
            try port.press(button.element)
            return .done
        } catch {
            return error == .noAnswer ? .unconfirmed : .failed
        }
    }
}

public struct PreparedOpening: Sendable {
    let window: FollowedWindow
    let port: any AccessibilityPort

    public func perform() -> JobAnswerResult {
        do {
            try port.bringToFront(window.element, of: window.processID)
            return .done
        } catch {
            return error == .noAnswer ? .unconfirmed : .failed
        }
    }
}

struct TopQuestion {
    let part: WindowPart
    let window: AccessibilityElement
}

public enum DialogPreparation: Sendable {
    case ready(PreparedDialogPress)
    case refused(JobAnswerResult)
}

public extension AccessibilityReader {
    private static let lookBudget = Duration.milliseconds(300)
    private static let mostParts = 400

    func follow(_ front: FrontApp) -> FollowStart {
        do {
            guard let element = try windowToFollow(of: front.processID, until: port.now + Self.lookBudget) else {
                return .refused(.noWindow)
            }
            let window = FollowedWindow(
                processID: front.processID,
                element: element,
                isProtected: WindowRules.isProtected(front)
            )
            return .following(window, look(at: window))
        } catch {
            return .refused(error == .notAllowed ? .accessNeeded : error == .gone ? .noWindow : .notResponding)
        }
    }

    func look(at window: FollowedWindow) -> JobLook {
        guard port.isRunning(window.processID) else {
            return .appQuit
        }
        do {
            return try read(window, until: port.now + Self.lookBudget)
        } catch {
            return switch error {
            case .notAllowed: .accessNeeded
            case .noAnswer: port.isRunning(window.processID) ? .notResponding : .appQuit
            case .gone: .windowClosed
            }
        }
    }

    func prepare(button index: Int, of dialog: DialogLook, in window: FollowedWindow) -> DialogPreparation {
        guard dialog.buttons.indices.contains(index) else {
            return .refused(.dialogChanged)
        }
        return switch look(at: window) {
        case let .asks(_, now, _) where now == dialog:
            .ready(PreparedDialogPress(dialog: dialog, button: dialog.buttons[index], port: port))
        case .notVisible, .notResponding:
            .refused(.notReady)
        case .asks, .running, .windowClosed, .appQuit, .accessNeeded:
            .refused(.dialogChanged)
        }
    }

    func opening(_ window: FollowedWindow) -> PreparedOpening {
        PreparedOpening(window: window, port: port)
    }

    private func windowToFollow(
        of processID: Int32,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        guard let focused = try port.focusedWindow(of: processID) else {
            return nil
        }
        var window = try port.windowPart(focused)
        while window.role == WindowRules.sheet, port.now < deadline, let parent = try port.parent(of: window.element) {
            window = try port.windowPart(parent)
        }
        guard window.isModal else {
            return window.element
        }
        let main = try port.mainWindow(of: processID)
        do {
            if let main, try parts([main], until: deadline).first?.isModal == false {
                return main
            }
            let windows = try parts(port.windows(of: processID), until: deadline).filter { !$0.isModal }
            return (windows.first { $0.subrole == WindowRules.standardWindow } ?? windows.first ?? window).element
        } catch .noAnswer {
            return main ?? window.element
        }
    }

    private func read(
        _ window: FollowedWindow,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> JobLook {
        let root = try port.windowPart(window.element)
        let title = JobText(root.title).value
        let level = try parts(root.children, until: deadline)
        let windows = try port.windows(of: window.processID)
        if let open = try question(over: root, level: level, windows: windows, until: deadline) {
            let question = open.part
            guard let inside = try allParts(under: question, isQuestion: true, until: deadline) else {
                return .notResponding
            }
            if let bar = inside.first(where: { $0.role == WindowRules.progress }) {
                return .running(
                    title: title,
                    WindowRules.jobProgress(of: bar),
                    isInAnotherWindow: open.window != root.element
                )
            }
            let dialog = WindowRules.dialog(question, parts: inside, isProtected: window.isProtected)
            return .asks(title: title, dialog, isInAnotherWindow: open.window != root.element)
        }
        let inside = try allParts(under: root, isQuestion: false, until: deadline)
        let bar = inside?.first { $0.role == WindowRules.progress }
        let progress = bar.map(WindowRules.jobProgress) ?? (inside == nil ? nil : .notShown)
        return windows.contains(root.element)
            ? .running(title: title, progress) : .notVisible(title: title, progress)
    }

    internal func question(
        over root: WindowPart,
        level: [WindowPart],
        windows: [AccessibilityElement],
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> TopQuestion? {
        let modal = try parts(windows, until: deadline).first(where: \.isModal) ?? (root.isModal ? root : nil)
        let window = modal ?? root
        var top = modal
        var inside = window.element == root.element ? level : try parts(window.children, until: deadline)
        while let sheet = inside.first(where: { $0.role == WindowRules.sheet }) {
            top = sheet
            inside = try parts(sheet.children, until: deadline)
        }
        return top.map { TopQuestion(part: $0, window: window.element) }
    }

    private func allParts(
        under root: WindowPart,
        isQuestion: Bool,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> [WindowPart]? {
        var waiting = root.children
        var found: [WindowPart] = []
        while !waiting.isEmpty {
            guard found.count + waiting.count <= Self.mostParts, port.now < deadline else {
                return nil
            }
            let level = try parts(waiting, isQuestion: isQuestion, until: deadline)
            found += level
            waiting = level.filter(WindowRules.holdsParts).flatMap(\.children)
        }
        return found
    }

    internal func parts(
        _ elements: [AccessibilityElement],
        isQuestion: Bool = false,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> [WindowPart] {
        var parts: [WindowPart] = []
        for element in elements {
            guard port.now < deadline, !Task.isCancelled else {
                throw .noAnswer
            }
            do {
                try parts.append(isQuestion ? port.questionPart(element) : port.windowPart(element))
            } catch .gone {
                continue
            } catch {
                throw error
            }
        }
        return parts
    }
}

extension AccessibilityPort {
    func questionPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        var part = try windowPart(element)
        if part.role == WindowRules.staticText {
            part.text = try text(of: element)
        }
        return part
    }
}
