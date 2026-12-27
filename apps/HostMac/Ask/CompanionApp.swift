import AccessibilityReader
import AppKit
import CoreProtocol
import Security

struct CompanionApp: Sendable {
    private static let bundleID = CompanionCommand.applicationID
    private static let rule = "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] "
        + "= \"2DC432GLL2\""

    let open: @MainActor @Sendable () async -> CompanionResult
    let isInFront: @Sendable (Int32) -> Bool

    static let unavailable = Self(open: { .notInstalled }, isInFront: { _ in false })
    static let live = Self(open: openApp, isInFront: isActive)

    @MainActor
    private static func openApp() async -> CompanionResult {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else { return .notInstalled }
        guard isInstalledApp(url) else { return .failed }
        do {
            let app = try await workspace.openApplication(at: url, configuration: .init())
            return app.bundleIdentifier == bundleID ? .opened : .failed
        } catch {
            return .failed
        }
    }

    static func isInstalledApp(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard let requirement, SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    private static func isActive(_ processID: Int32) -> Bool {
        var code: SecCode?
        let process = [kSecGuestAttributePid: processID] as CFDictionary
        guard let requirement, SecCodeCopyGuestWithAttributes(nil, process, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return false }
        return (try? SystemAccessibilityPort().isFrontmost(processID)) == true
    }

    private static var requirement: SecRequirement? {
        var result: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &result) == errSecSuccess else { return nil }
        return result
    }
}
