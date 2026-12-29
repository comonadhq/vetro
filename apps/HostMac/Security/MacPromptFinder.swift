import AppKit
import CoreGraphics
import CoreProtocol

struct OpenMacPrompt: Equatable, Sendable {
    let prompt: MacPrompt
    let window: Int
}

protocol MacPromptFinding: Sendable {
    func openPrompt() -> OpenMacPrompt?
}

struct ShownWindow: Equatable, Sendable {
    let number: Int
    let owner: pid_t
    let program: String
    let alpha: Double
    let size: CGSize
}

struct SystemMacPromptFinder: MacPromptFinding {
    private struct Owner {
        let bundle: String
        let identifier: String
        let prompt: MacPrompt
    }

    private static let sealedFolder = "/System/Library/"
    private static let smallestSide: CGFloat = 40
    private static let owners = [
        Owner(bundle: "/SecurityAgent.bundle/", identifier: "com.apple.SecurityAgent", prompt: .password),
        Owner(bundle: "/coreautha.bundle/", identifier: "com.apple.LocalAuthentication.UIAgent", prompt: .touchID),
        Owner(
            bundle: "/AuthorizationPromptService.app/",
            identifier: "com.apple.tcc.AuthorizationPromptService",
            prompt: .permission
        ),
        Owner(
            bundle: "/UserNotificationCenter.app/",
            identifier: "com.apple.UserNotificationCenter",
            prompt: .question
        ),
        Owner(
            bundle: "/universalAccessAuthWarn.app/",
            identifier: "com.apple.accessibility.universalAccessAuthWarn",
            prompt: .question
        ),
        Owner(bundle: "/CoreLocationAgent.app/", identifier: "com.apple.CoreLocationAgent", prompt: .question),
        Owner(bundle: "/CoreServicesUIAgent.app/", identifier: "com.apple.coreservices.uiagent", prompt: .question)
    ]

    static var identifiers: Set<String> {
        Set(owners.map(\.identifier))
    }

    func openPrompt() -> OpenMacPrompt? {
        Self.openPrompt(among: Self.shownWindows(), isFromApple: AppleProgram.isSigned)
    }

    static func openPrompt(among windows: [ShownWindow], isFromApple: (pid_t) -> Bool) -> OpenMacPrompt? {
        let visible = windows.filter { window in
            window.alpha > 0 && min(window.size.width, window.size.height) >= smallestSide
                && window.program.hasPrefix(sealedFolder) && !window.program.contains("/../")
        }
        for owner in owners {
            let own = visible.filter { $0.program.contains(owner.bundle) && isFromApple($0.owner) }
            if let window = own.map(\.number).max() {
                return OpenMacPrompt(prompt: owner.prompt, window: window)
            }
        }
        return nil
    }

    private static func shownWindows() -> [ShownWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard let number = window[kCGWindowNumber as String] as? Int,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t,
                  let program = program(of: owner),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds)
            else {
                return nil
            }
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 1
            return ShownWindow(number: number, owner: owner, program: program, alpha: alpha, size: frame.size)
        }
    }

    private static func program(of owner: pid_t) -> String? {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = proc_pidpath(owner, &path, UInt32(path.count))
        return count > 0 ? String(bytes: path.prefix(Int(count)), encoding: .utf8) : nil
    }
}

struct NoMacPrompts: MacPromptFinding {
    func openPrompt() -> OpenMacPrompt? {
        nil
    }
}
