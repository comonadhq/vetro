import CoreGraphics
import CoreProtocol

public extension AccessibilityReader {
    struct ImmediateClickTarget: Sendable {
        public let element: AccessibilityElement
        public let kind: AskTargetKind
        public let name: String
        public let isOn: Bool?
    }

    enum ImmediateClickCheck: Sendable {
        case target(ImmediateClickTarget)
        case unavailable
        case rejected
    }

    nonisolated func immediateClickCheck(at point: CGPoint, in front: FrontApp) -> ImmediateClickCheck {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true else { return .rejected }
        guard var current = try? port.element(at: point) else { return .unavailable }
        guard port.processID(of: current) == front.processID else { return .rejected }
        var matched: ImmediateClickTarget?
        var reachedWindow = false
        for depth in 0 ..< 32 {
            guard port.processID(of: current) == front.processID,
                  let part = try? port.windowPart(current) else { return .rejected }
            if part.role == "AXWebArea" || WindowRules.isQuestion(part) { return .rejected }
            if matched == nil, depth < 4, part.isEnabled,
               let kind = Self.immediateKind(for: part) {
                let isOn: Bool? = kind == .onOffSwitch
                    ? (part.number == 0 ? false : part.number == 1 ? true : nil)
                    : nil
                matched = ImmediateClickTarget(
                    element: current,
                    kind: kind,
                    name: part.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    isOn: isOn
                )
            }
            if part.role == "AXWindow" {
                reachedWindow = true
                break
            }
            guard let parent = try? port.parent(of: current) else { break }
            current = parent
        }
        guard reachedWindow else { return .rejected }
        return matched.map(ImmediateClickCheck.target) ?? .unavailable
    }

    nonisolated func immediateClickTarget(at point: CGPoint, in front: FrontApp) -> ImmediateClickTarget? {
        guard case let .target(target) = immediateClickCheck(at: point, in: front) else {
            return nil
        }
        return target
    }

    enum ImmediateFieldCheck: Equatable, Sendable {
        case native(name: String?)
        case excluded
    }

    nonisolated func immediateFieldCheck(
        for element: AccessibilityElement,
        in front: FrontApp
    ) -> ImmediateFieldCheck {
        guard front.canAsk, (try? port.isFrontmost(front.processID)) == true,
              port.processID(of: element) == front.processID,
              let part = try? port.windowPart(element),
              part.isEnabled,
              Self.immediateKind(for: part) == .field else { return .excluded }
        var current = element
        var reachedWindow = false
        for _ in 0 ..< 32 {
            guard let parent = try? port.parent(of: current) else { break }
            guard port.processID(of: parent) == front.processID,
                  let parentPart = try? port.windowPart(parent) else { return .excluded }
            if parentPart.role == "AXWebArea" || WindowRules.isQuestion(parentPart) { return .excluded }
            if parentPart.role == "AXWindow" {
                reachedWindow = true
                break
            }
            current = parent
        }
        guard reachedWindow else { return .excluded }
        let name = part.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return .native(name: name.isEmpty ? nil : name)
    }

    nonisolated func immediateFieldName(for element: AccessibilityElement, in front: FrontApp) -> String? {
        guard case let .native(name) = immediateFieldCheck(for: element, in: front) else {
            return nil
        }
        return name
    }

    private static func immediateKind(for part: WindowPart) -> AskTargetKind? {
        let excludedSubroles: Set = [
            "AXSecureTextField", "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"
        ]
        if let subrole = part.subrole, excludedSubroles.contains(subrole) { return nil }
        return switch part.role {
        case "AXButton": .button
        case "AXMenuButton", "AXPopUpButton": .menu
        case "AXCheckBox", "AXSwitch": .onOffSwitch
        case "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox": .field
        case "AXRadioButton": .tab
        default: nil
        }
    }

    nonisolated func immediateTextFocus(in processID: Int32, isTerminal: Bool) -> TextFocusReading? {
        guard let focusPort else { return nil }
        do {
            return try TextFocusRules.reading(
                of: focusPort.focusedElement(of: processID),
                in: processID,
                isTerminal: isTerminal
            )
        } catch .noAnswer {
            return nil
        } catch {
            return .noField
        }
    }

    func textFocus(in processID: Int32, isTerminal: Bool) -> TextFocusReading? {
        immediateTextFocus(in: processID, isTerminal: isTerminal)
    }

    func watchFocus(of processID: Int32, onChange: @escaping @Sendable () -> Void) async -> FocusWatch? {
        for wait in Self.watchWaits {
            guard await (try? Task.sleep(for: wait)) != nil else {
                return nil
            }
            do {
                return try focusPort?.watchFocus(of: processID, onChange: onChange)
            } catch .noAnswer {
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    private static let watchWaits: [Duration] = [.zero, .milliseconds(300), .seconds(1), .seconds(3)]
}
