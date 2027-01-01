import ApplicationServices
import AskEngine
import CoreProtocol
import Foundation

public struct PageControls: Sendable {
    let window: ScreenLook.WindowReference
    let front: FrontApp
}

public struct PageAccess: Sendable {
    let enabled: @Sendable () -> Bool?
    let change: @Sendable (Bool) -> Bool
}

public extension SystemAccessibilityPort {
    func pageAccess(in front: FrontApp) -> PageAccess? {
        let element = AccessibilityElement(AXUIElementCreateApplication(front.processID))
        let name = front.pageAttribute
        let access = PageAccess(
            enabled: { try? attribute(name, of: element.reference) as? Bool },
            change: { active in
                let status = AXUIElementSetAttributeValue(element.reference, name as CFString, active as CFBoolean)
                if status == .success { return true }
                return name == SystemWindowPort.enhancedInterface &&
                    (try? attribute(name, of: element.reference) as? Bool) == active
            }
        )
        return access.enabled() == nil ? nil : access
    }
}

private extension FrontApp {
    var pageAttribute: String {
        let browsers = [
            "com.google.Chrome",
            "org.chromium.Chromium",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "company.thebrowser.Browser",
            "com.vivaldi.Vivaldi"
        ]
        if opensWebPages, browsers.contains(where: {
            app.bundleID.value == $0 || app.bundleID.value.hasPrefix($0 + ".")
        }) { return SystemWindowPort.enhancedInterface }
        return "AXManualAccessibility"
    }
}

public extension AccessibilityReader {
    func pageControls(
        in look: ScreenLook, of front: FrontApp, while valid: @Sendable () -> Bool
    ) -> PageControls? {
        guard front.canAsk, look.processID == front.processID, let window = look.window,
              !look.reading.isQuestion, look.reading.isComplete, !look.containsPage,
              valid(), (try? port.isFrontmost(front.processID)) == true,
              port.pageAccess(in: front) != nil, valid() else { return nil }
        return PageControls(window: window, front: front)
    }

    func readPage(_ page: PageControls, while valid: @Sendable () -> Bool) async -> ScreenAnswer {
        let front = page.front
        guard !checkingPage, front.canAsk, valid(), (try? port.isFrontmost(front.processID)) == true,
              case let .read(before) = readScreen(front, includeWindowTitle: true),
              before.window == page.window, !before.reading.isQuestion, valid() else { return .refused(.changed) }
        if before.containsPage { return .read(before.pageOnly) }
        guard before.reading.isComplete, let access = port.pageAccess(in: front), let active = access.enabled(),
              valid(), (try? port.isFrontmost(front.processID)) == true else { return .refused(.changed) }
        checkingPage = true
        defer { checkingPage = false }
        guard active || access.change(true) else { return .refused(.failed) }
        let answer = await waitForPageControls(page, while: valid)
        if !active, !access.change(false), !access.change(false) { return .refused(.unconfirmed) }
        return valid() ? answer : .refused(.stopped)
    }

    private func waitForPageControls(_ page: PageControls, while valid: @Sendable () -> Bool) async -> ScreenAnswer {
        let deadline = ContinuousClock.now + .seconds(4)
        for delay in [60, 120, 240, 440, 600, 700, 450, 500] {
            guard valid(), await (try? port.pause(for: .milliseconds(delay))) != nil, valid(),
                  ContinuousClock.now < deadline, (try? port.isFrontmost(page.front.processID)) == true,
                  case let .read(look) = readScreen(page.front, includeWindowTitle: true), valid(),
                  look.window == page.window, !look.reading.isQuestion else { return .refused(.changed) }
            if look.containsPage, look.reading.controls.contains(where: \.isMadeByPage) { return .read(look.pageOnly) }
        }
        return .refused(.nothingFound)
    }
}

private extension ScreenLook {
    var pageOnly: Self {
        let content = ScreenReading(
            app: reading.app,
            controls: reading.controls.filter(\.isMadeByPage),
            isQuestion: reading.isQuestion,
            hasWebContent: true,
            isComplete: reading.isComplete
        )
        return Self(
            unnamedButtons: [],
            reading: content,
            containsPage: true,
            window: window,
            processID: processID,
            focusedWindow: focusedWindow,
            parts: parts,
            ancestorRoles: ancestorRoles,
            windowFrame: windowFrame,
            question: question,
            questionParts: questionParts
        )
    }
}
