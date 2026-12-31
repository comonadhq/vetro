import ApplicationServices
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine

struct PromptButtonCandidate: Equatable, Sendable {
    let title: String
    let frame: CGRect?
    let isDefault: Bool
    let isCancel: Bool
}

struct MacPromptButtonNode: Sendable {
    let candidate: PromptButtonCandidate
    let press: @Sendable () -> Bool
}

struct MacPromptWindowSnapshot: Sendable {
    let texts: [String]
    let buttons: [MacPromptButtonNode]
}

struct InspectedMacPrompt: Equatable, Sendable {
    let open: OpenMacPrompt
    let approval: MacPromptApproval
    let rawTexts: [String]
    let allowButtonTitle: String
    let denyButtonTitle: String
}

enum MacPromptLiveState: Equatable, Sendable {
    case open(OpenMacPrompt)
    case closed
    case stopped(ApprovalEnd)
}

protocol MacPromptInspecting: Sendable {
    func inspect(_ open: OpenMacPrompt) -> InspectedMacPrompt?
    func perform(
        _ decision: ApprovalDecision,
        on inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState
    ) async -> ApprovalEnd
}

struct NoMacPromptInspector: MacPromptInspecting {
    func inspect(_: OpenMacPrompt) -> InspectedMacPrompt? { nil }

    func perform(
        _: ApprovalDecision,
        on _: InspectedMacPrompt,
        liveState _: @Sendable () async -> MacPromptLiveState
    ) async -> ApprovalEnd { .failed }
}

final class SystemMacPromptInspector: MacPromptInspecting {
    static let axTimeoutSeconds: Float = 0.3
    static let maxVisitedElements = 120
    static let maxDepth = 8
    private static let frameTolerance: CGFloat = 2
    private static let defaultSettleDuration = Duration.milliseconds(150)
    private static let hidHoldDuration = Duration.milliseconds(25)

    private static let allowTitles: Set<String> = [
        "allow", "always allow", "allow once", "allow while using", "ok",
        "continue", "open", "approve", "trust", "accept", "yes", "enable", "grant"
    ]
    private static let denyTitles: Set<String> = [
        "don't allow", "dont allow", "deny", "cancel", "decline", "not now", "no", "block", "disallow", "refuse"
    ]

    private let virtualMouse: (any VirtualMousePort)?
    private let windowReader: @Sendable (OpenMacPrompt) -> MacPromptWindowSnapshot?
    private let coordinateClickGuard: @Sendable (CGPoint, OpenMacPrompt) -> Bool
    private let cgClick: @Sendable (CGPoint) -> Bool
    private let settleDuration: Duration

    init(
        virtualMouse: (any VirtualMousePort)? = nil,
        windowReader: (@Sendable (OpenMacPrompt) -> MacPromptWindowSnapshot?)? = nil,
        coordinateClickGuard: @escaping @Sendable (CGPoint, OpenMacPrompt) -> Bool =
            SystemMacPromptFinder.isCoordinateClickTargetUnoccluded,
        cgClick: @escaping @Sendable (CGPoint) -> Bool = SystemMacPromptInspector.postCGEventClick,
        settleDuration: Duration = SystemMacPromptInspector.defaultSettleDuration
    ) {
        self.virtualMouse = virtualMouse
        self.windowReader = windowReader ?? SystemMacPromptInspector.readVerifiedWindowSnapshot
        self.coordinateClickGuard = coordinateClickGuard
        self.cgClick = cgClick
        self.settleDuration = settleDuration
    }

    func inspect(_ open: OpenMacPrompt) -> InspectedMacPrompt? {
        guard open.supportsRemoteDialogAction,
              let snapshot = windowReader(open)
        else { return nil }
        return Self.buildApproval(open: open, texts: snapshot.texts, buttons: snapshot.buttons.map(\.candidate))
    }

    func perform(
        _ decision: ApprovalDecision,
        on inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState
    ) async -> ApprovalEnd {
        var didActivate = false
        if let end = await attemptStep(decision, on: inspected, liveState: liveState, didActivate: &didActivate, {
            $0.node.press()
        }) {
            return end
        }
        guard !didActivate else {
            return .failed
        }
        if virtualMouse != nil,
           let end = await attemptStep(decision, on: inspected, liveState: liveState, didActivate: &didActivate, {
               guard let center = Self.verifiedClickCenter(for: $0.node.candidate.frame, in: $0.open),
                     self.coordinateClickGuard(center, $0.open)
               else { return false }
               return await self.clickViaVirtualMouse(at: center)
           }) {
            return end
        }
        guard !didActivate else {
            return .failed
        }
        let final = await attemptStep(decision, on: inspected, liveState: liveState, didActivate: &didActivate) {
            guard let center = Self.verifiedClickCenter(for: $0.node.candidate.frame, in: $0.open),
                  self.coordinateClickGuard(center, $0.open)
            else { return false }
            return self.cgClick(center)
        }
        return final ?? .failed
    }

    static func buildApproval(
        open: OpenMacPrompt,
        texts: [String],
        buttons: [PromptButtonCandidate]
    ) -> InspectedMacPrompt? {
        guard open.supportsRemoteDialogAction,
              let selection = selectButtons(from: buttons)
        else { return nil }
        let cleanedTexts = deduplicatedNonEmpty(texts)
        let defaultTitle = open.prompt == .permission ? "macOS asks for permission." : "macOS shows a dialog."
        let title = truncateUTF8(cleanedTexts.first ?? defaultTitle, maxBytes: MacPromptApproval.maxTitleBytes)
        let message = truncateUTF8(
            cleanedTexts.dropFirst().joined(separator: "\n"),
            maxBytes: MacPromptApproval.maxMessageBytes
        )
        let allowLabel = truncateUTF8(selection.allow.title, maxBytes: MacPromptApproval.maxButtonLabelBytes)
        let denyLabel = truncateUTF8(selection.deny.title, maxBytes: MacPromptApproval.maxButtonLabelBytes)
        guard let approval = try? MacPromptApproval(
            prompt: open.prompt,
            title: title,
            message: message,
            allowLabel: allowLabel,
            denyLabel: denyLabel
        ) else { return nil }
        return InspectedMacPrompt(
            open: open,
            approval: approval,
            rawTexts: texts,
            allowButtonTitle: selection.allow.title,
            denyButtonTitle: selection.deny.title
        )
    }

    private struct LiveButtonTarget {
        let node: MacPromptButtonNode
        let open: OpenMacPrompt
    }

    private enum LiveButtonCheck {
        case ready(LiveButtonTarget)
        case finish(ApprovalEnd)
    }

    private enum OpenTargetCheck {
        case success(OpenMacPrompt)
        case failure(ApprovalEnd)
    }

    private func attemptStep(
        _ decision: ApprovalDecision,
        on inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState,
        didActivate: inout Bool,
        _ activate: (LiveButtonTarget) async -> Bool
    ) async -> ApprovalEnd? {
        switch await resolveLiveButton(decision, expected: inspected, liveState: liveState, closedIsDone: didActivate) {
        case let .ready(target):
            guard await activate(target) else { return nil }
            didActivate = true
            return await awaitDismissal(expected: inspected, liveState: liveState)
        case let .finish(end):
            return end
        }
    }

    private func resolveLiveButton(
        _ decision: ApprovalDecision,
        expected inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState,
        closedIsDone: Bool
    ) async -> LiveButtonCheck {
        let currentOpen: OpenMacPrompt
        switch await verifyOpenTarget(expected: inspected, liveState: liveState, closedIsDone: closedIsDone) {
        case let .success(open): currentOpen = open
        case let .failure(end): return .finish(end)
        }
        guard let snapshot = windowReader(currentOpen),
              let rechecked = Self.buildApproval(
                  open: currentOpen, texts: snapshot.texts, buttons: snapshot.buttons.map(\.candidate)
              ),
              Self.matchesInspectedContent(inspected, rechecked)
        else { return .finish(.changed) }
        let targetTitle = decision == .approved ? rechecked.allowButtonTitle : rechecked.denyButtonTitle
        let matchingNodes = snapshot.buttons.filter { $0.candidate.title == targetTitle }
        guard matchingNodes.count == 1, let node = matchingNodes.first else { return .finish(.changed) }
        switch await verifyOpenTarget(expected: inspected, liveState: liveState, closedIsDone: closedIsDone) {
        case let .success(recheckedOpen):
            return recheckedOpen.frame == currentOpen.frame
                ? .ready(LiveButtonTarget(node: node, open: recheckedOpen))
                : .finish(.changed)
        case let .failure(end): return .finish(end)
        }
    }

    private func verifyOpenTarget(
        expected inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState,
        closedIsDone: Bool
    ) async -> OpenTargetCheck {
        guard !Task.isCancelled else { return .failure(.withdrawn) }
        switch await liveState() {
        case let .open(open):
            return Self.matchesTarget(inspected.open, current: open)
                ? .success(open)
                : .failure(closedIsDone ? .done : .changed)
        case .closed: return .failure(closedIsDone ? .done : .changed)
        case let .stopped(end): return .failure(end)
        }
    }

    private func awaitDismissal(
        expected inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState
    ) async -> ApprovalEnd? {
        if settleDuration > .zero { try? await Task.sleep(for: settleDuration) }
        switch await liveState() {
        case let .open(open): return Self.matchesTarget(inspected.open, current: open) ? nil : .done
        case .closed: return .done
        case let .stopped(end): return end
        }
    }

    private func clickViaVirtualMouse(at point: CGPoint) async -> Bool {
        guard let virtualMouse else { return false }
        CGWarpMouseCursorPosition(point)
        do {
            try virtualMouse.send(
                RelativeMouseReport.encode(RelativeMouseState(buttons: RelativeMouseState.leftButtonMask))
            )
        } catch {
            try? virtualMouse.send(RelativeMouseReport.encode(.neutral))
            virtualMouse.close()
            return false
        }
        try? await Task.sleep(for: Self.hidHoldDuration)
        do {
            try virtualMouse.send(RelativeMouseReport.encode(.neutral))
            return true
        } catch {
            virtualMouse.close()
            return false
        }
    }
}

private extension SystemMacPromptInspector {
    static func matchesInspectedContent(_ expected: InspectedMacPrompt, _ live: InspectedMacPrompt) -> Bool {
        live.approval == expected.approval
            && live.rawTexts == expected.rawTexts
            && live.allowButtonTitle == expected.allowButtonTitle
            && live.denyButtonTitle == expected.denyButtonTitle
    }

    static func matchesTarget(_ expected: OpenMacPrompt, current: OpenMacPrompt) -> Bool {
        current.window == expected.window && current.ownerPID == expected.ownerPID
    }

    static func verifiedClickCenter(for frame: CGRect?, in open: OpenMacPrompt) -> CGPoint? {
        guard let frame, frame.width > 0, frame.height > 0 else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard open.frame.contains(center) else { return nil }
        return center
    }

    static func selectButtons(
        from buttons: [PromptButtonCandidate]
    ) -> (allow: PromptButtonCandidate, deny: PromptButtonCandidate)? {
        let denyMatches = buttons.filter(isDenyCandidate)
        let allowMatches = buttons.filter(isAllowCandidate)
        guard denyMatches.count == 1,
              allowMatches.count == 1,
              let deny = denyMatches.first,
              let allow = allowMatches.first,
              allow != deny
        else { return nil }
        return (allow: allow, deny: deny)
    }

    static func normalizedTitle(_ title: String) -> String {
        title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
    }

    static func isDenyCandidate(_ candidate: PromptButtonCandidate) -> Bool {
        let normalized = normalizedTitle(candidate.title)
        return denyTitles.contains(normalized) || (candidate.isCancel && !allowTitles.contains(normalized))
    }

    static func isAllowCandidate(_ candidate: PromptButtonCandidate) -> Bool {
        !isDenyCandidate(candidate) && allowTitles.contains(normalizedTitle(candidate.title))
    }

    static func deduplicatedNonEmpty(_ values: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var bytes = 0
        var end = text.startIndex
        while end < text.endIndex {
            let next = text.index(after: end)
            let step = text[end ..< next].utf8.count
            if bytes + step > maxBytes { break }
            bytes += step
            end = next
        }
        return String(text[..<end])
    }

    static func postCGEventClick(at point: CGPoint) -> Bool {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: point,
            mouseButton: .left
        ), let up = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else { return false }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

private struct AXWalkState {
    let defaultButton: AXUIElement?
    let cancelButton: AXUIElement?
    var visited = 0
    var texts: [String] = []
    var buttons: [MacPromptButtonNode] = []
}

private extension SystemMacPromptInspector {
    static func readVerifiedWindowSnapshot(for open: OpenMacPrompt) -> MacPromptWindowSnapshot? {
        guard open.ownerPID > 0, open.frame.width > 0, open.frame.height > 0 else { return nil }
        let app = AXUIElementCreateApplication(open.ownerPID)
        AXUIElementSetMessagingTimeout(app, axTimeoutSeconds)
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let windows = rawWindows as? [AXUIElement],
              let matchedWindow = uniqueMatchingWindow(in: windows, for: open)
        else { return nil }
        AXUIElementSetMessagingTimeout(matchedWindow, axTimeoutSeconds)
        var state = AXWalkState(
            defaultButton: copyElement(matchedWindow, attribute: kAXDefaultButtonAttribute as CFString),
            cancelButton: copyElement(matchedWindow, attribute: kAXCancelButtonAttribute as CFString)
        )
        if let windowTitle = copyString(matchedWindow, attribute: kAXTitleAttribute as CFString), !windowTitle.isEmpty {
            state.texts.append(windowTitle)
        }
        walkElement(matchedWindow, depth: 0, state: &state)
        return MacPromptWindowSnapshot(texts: state.texts, buttons: state.buttons)
    }

    static func uniqueMatchingWindow(in windows: [AXUIElement], for open: OpenMacPrompt) -> AXUIElement? {
        let near = windows.filter { window in
            copyFrame(window).map { frameMatches($0, open.frame) } ?? false
        }
        return near.count == 1 ? near.first : nil
    }

    static func frameMatches(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= frameTolerance
            && abs(first.minY - second.minY) <= frameTolerance
            && abs(first.width - second.width) <= frameTolerance
            && abs(first.height - second.height) <= frameTolerance
    }

    static func walkElement(_ element: AXUIElement, depth: Int, state: inout AXWalkState) {
        guard depth <= maxDepth, state.visited < maxVisitedElements else { return }
        state.visited += 1
        let role = copyString(element, attribute: kAXRoleAttribute as CFString) ?? ""
        if role == kAXStaticTextRole as String {
            if let value = copyString(element, attribute: kAXValueAttribute as CFString)
                ?? copyString(element, attribute: kAXTitleAttribute as CFString)
                ?? copyString(element, attribute: kAXDescriptionAttribute as CFString),
               !value.isEmpty {
                state.texts.append(value)
            }
        } else if role == kAXButtonRole as String {
            if let rawTitle = copyString(element, attribute: kAXTitleAttribute as CFString)
                ?? copyString(element, attribute: kAXDescriptionAttribute as CFString) {
                let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    let candidate = PromptButtonCandidate(
                        title: title,
                        frame: copyFrame(element),
                        isDefault: state.defaultButton.map { CFEqual($0, element) } ?? false,
                        isCancel: state.cancelButton.map { CFEqual($0, element) } ?? false
                    )
                    let box = UncheckedAXButtonBox(element: element)
                    state.buttons.append(MacPromptButtonNode(
                        candidate: candidate,
                        press: { AXUIElementPerformAction(box.element, kAXPressAction as CFString) == .success }
                    ))
                }
            }
            return
        }
        for child in copyChildren(element) {
            walkElement(child, depth: depth + 1, state: &state)
        }
    }

    static func copyString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    static func copyElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func copyChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement]
        else { return [] }
        return children
    }

    static func copyFrame(_ element: AXUIElement) -> CGRect? {
        var rawPos: CFTypeRef?
        var rawSize: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &rawPos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &rawSize) == .success,
              let rawPos, let rawSize,
              CFGetTypeID(rawPos) == AXValueGetTypeID(),
              CFGetTypeID(rawSize) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(rawPos, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(rawSize, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

private struct UncheckedAXButtonBox: @unchecked Sendable {
    let element: AXUIElement
}
