import AccessibilityReader
import AppKit
import CoreGraphics
import CoreProtocol

struct OpenMacPrompt: Equatable, Sendable {
    let prompt: MacPrompt
    let window: Int
    let ownerPID: pid_t
    let frame: CGRect
    let supportsRemoteDialogAction: Bool

    init(
        prompt: MacPrompt,
        window: Int,
        ownerPID: pid_t = 0,
        frame: CGRect = .zero,
        supportsRemoteDialogAction: Bool? = nil
    ) {
        self.prompt = prompt
        self.window = window
        self.ownerPID = ownerPID
        self.frame = frame
        self.supportsRemoteDialogAction = supportsRemoteDialogAction ?? prompt.supportsRemoteDialogAction
    }
}

protocol MacPromptFinding: Sendable {
    func openPrompt() -> OpenMacPrompt?
    func screenQuestions() -> Set<Int>
}

extension OpenMacPrompt {
    var canAskAboutTheScreen: Bool {
        prompt == .question && !supportsRemoteDialogAction
    }
}

extension MacPromptFinding {
    func screenQuestions() -> Set<Int> {
        Set([openPrompt()].compactMap(\.self).filter(\.canAskAboutTheScreen).map(\.window))
    }
}

struct ShownWindow: Equatable, Sendable {
    let number: Int
    let owner: pid_t
    let program: String
    let alpha: Double
    let frame: CGRect

    var size: CGSize {
        frame.size
    }

    init(number: Int, owner: pid_t, program: String, alpha: Double, size: CGSize) {
        self.number = number
        self.owner = owner
        self.program = program
        self.alpha = alpha
        frame = CGRect(origin: .zero, size: size)
    }

    init(number: Int, owner: pid_t, program: String, alpha: Double, frame: CGRect) {
        self.number = number
        self.owner = owner
        self.program = program
        self.alpha = alpha
        self.frame = frame
    }
}

struct SystemMacPromptFinder: MacPromptFinding {
    private struct Owner {
        let bundles: [String]
        let identifier: String
        let prompt: MacPrompt
        let supportsRemoteDialogAction: Bool

        init(
            bundle: String,
            identifier: String,
            prompt: MacPrompt,
            supportsRemoteDialogAction: Bool? = nil
        ) {
            bundles = [bundle]
            self.identifier = identifier
            self.prompt = prompt
            self.supportsRemoteDialogAction = supportsRemoteDialogAction ?? prompt.supportsRemoteDialogAction
        }

        init(
            bundles: [String],
            identifier: String,
            prompt: MacPrompt,
            supportsRemoteDialogAction: Bool? = nil
        ) {
            self.bundles = bundles
            self.identifier = identifier
            self.prompt = prompt
            self.supportsRemoteDialogAction = supportsRemoteDialogAction ?? prompt.supportsRemoteDialogAction
        }
    }

    private static let sealedFolder = "/System/Library/"
    private static let smallestSide: CGFloat = 40
    private static let owners = [
        Owner(
            bundles: ["/SecurityAgent.bundle/", "/SecurityAgent.app/"],
            identifier: "com.apple.SecurityAgent",
            prompt: .password
        ),
        Owner(bundle: "/coreautha.bundle/", identifier: "com.apple.LocalAuthentication.UIAgent", prompt: .touchID),
        Owner(
            bundle: "/AuthorizationPromptService.app/",
            identifier: "com.apple.tcc.AuthorizationPromptService",
            prompt: .permission
        ),
        Owner(
            bundle: "/UserNotificationCenter.app/",
            identifier: "com.apple.UserNotificationCenter",
            prompt: .question,
            supportsRemoteDialogAction: false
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

    func screenQuestions() -> Set<Int> {
        let open = Self.prompts(among: Self.shownWindows(), isFromApple: AppleProgram.isSigned)
        return Set(open.filter(\.canAskAboutTheScreen).map(\.window))
    }

    static func openPrompt(among windows: [ShownWindow], isFromApple: (pid_t) -> Bool) -> OpenMacPrompt? {
        let open = prompts(among: windows, isFromApple: isFromApple)
        return open.first {
            $0.prompt == .password || $0.prompt == .touchID || $0.supportsRemoteDialogAction
        } ?? open.first
    }

    static func prompts(among windows: [ShownWindow], isFromApple: (pid_t) -> Bool) -> [OpenMacPrompt] {
        let visible = windows.filter { window in
            window.alpha > 0 && min(window.size.width, window.size.height) >= smallestSide
                && window.program.hasPrefix(sealedFolder) && !window.program.contains("/../")
        }
        return visible.compactMap { window in
            guard let owner = owners.first(where: { owner in
                owner.bundles.contains { window.program.contains($0) }
            }), isFromApple(window.owner) else {
                return nil
            }
            return OpenMacPrompt(
                prompt: owner.prompt,
                window: window.number,
                ownerPID: window.owner,
                frame: window.frame,
                supportsRemoteDialogAction: owner.supportsRemoteDialogAction
            )
        }
    }

    static func shownWindows() -> [ShownWindow] {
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
            return ShownWindow(number: number, owner: owner, program: program, alpha: alpha, frame: frame)
        }
    }

    static func isPointUnoccluded(
        at point: CGPoint,
        in open: OpenMacPrompt,
        among windows: [ShownWindow]
    ) -> Bool {
        for window in windows {
            if window.number == open.window {
                return window.owner == open.ownerPID && window.frame.contains(point)
            }
            if window.alpha > 0, window.owner != open.ownerPID, window.frame.contains(point) {
                return false
            }
        }
        return false
    }

    static func isCoordinateClickTargetUnoccluded(at point: CGPoint, for open: OpenMacPrompt) -> Bool {
        guard isPointUnoccluded(at: point, in: open, among: shownWindows()),
              let hit = try? SystemAccessibilityPort().element(at: point) else {
            return false
        }
        return hit.processID == open.ownerPID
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
