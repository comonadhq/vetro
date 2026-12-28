import AccessibilityReader
import AppKit
import CoreProtocol

struct DesktopSite: Equatable, Sendable {
    let url: URL
    private let installation: InstalledMacApp
    private let command: String

    var browser: String { installation.url.path }
    var browserName: String { installation.name }
    var bundle: String { installation.bundleID }

    private static let browsers = [
        "safari": "com.apple.Safari", "safari technology preview": "com.apple.SafariTechnologyPreview",
        "firefox": "org.mozilla.firefox", "chrome": "com.google.Chrome", "google chrome": "com.google.Chrome",
        "edge": "com.microsoft.edgemac", "microsoft edge": "com.microsoft.edgemac",
        "brave": "com.brave.Browser", "brave browser": "com.brave.Browser", "arc": "company.thebrowser.Browser"
    ]

    static func selection(_ text: String) -> (command: String, name: String)? {
        guard let match = text.wholeMatch(of: /(.+) (?:in|with) ([a-zA-Z ]+?)[.]?/.ignoresCase()),
              browsers[match.2.lowercased()] != nil else { return nil }
        return (String(match.1), String(match.2))
    }

    static func destination(_ input: String) -> URL? {
        if let search = input.wholeMatch(of: /(?:search the web for|web search|search online for) (.+)/.ignoresCase()) {
            return SearchSite.destination("duckduckgo", query: String(search.1))
        }
        guard let link = input.wholeMatch(of: /(?:open|visit|go to|browse to) (\S+)/.ignoresCase()) else { return nil }
        let value = String(link.1)
        let address = value.lowercased().hasPrefix("https://") ? value : "https://" + value
        guard address.utf8.allSatisfy({ (33 ... 126).contains($0) }), !address.contains("\\"),
              !address.contains("#"), let url = URL(string: address, encodingInvalidCharacters: false),
              url.user == nil, url.password == nil, url.port == nil, let host = url.host(),
              host.count <= 253, host.contains("."), !host.lowercased().hasSuffix(".local"),
              let last = host.split(separator: ".").last, last.count > 1, last.allSatisfy(\.isLetter),
              host.components(separatedBy: ".").allSatisfy({
                  !$0.lowercased().hasPrefix("xn--") && $0
                      .wholeMatch(of: /[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?/) != nil
              }) else { return nil }
        return url
    }

    static func resolve(_ text: String, from front: FrontApp) -> Self? {
        let choice = selection(text)
        guard let url = destination(choice?.command ?? text) else { return nil }
        let workspace = NSWorkspace.shared
        let target: URL?
        let expected = choice.flatMap { browsers[$0.name.lowercased()] }
        if let expected {
            target = workspace.urlForApplication(withBundleIdentifier: expected)
        } else if front.opensWebPages {
            target = NSRunningApplication(processIdentifier: front.processID)?.bundleURL
        } else {
            target = workspace.urlForApplication(toOpen: url)
        }
        guard let target, let app = InstalledMacApp(url: target), browsers.values.contains(app.bundleID),
              !ProtectedApps.isNeverAsked(app.bundleID), expected == nil || expected == app.bundleID else { return nil }
        return Self(url: url, installation: app, command: text)
    }

    @MainActor
    func dispatch(
        from front: FrontApp,
        on mac: HostSessionController,
        source: ScreenLink?,
        while allowed: @escaping @Sendable () -> Bool
    ) async -> DesktopApplications.Result {
        let arrival = DesktopArrival()
        let active = mac.ask.services.applications.isFrontmost
        let result = await mac.inputEngine.performLocalAction(
            in: bundle,
            while: allowed,
            unless: {
                guard Self.resolve(command, from: front) == self, installation.verified(),
                      source?.isCurrent(while: allowed) != false else { return .changed }
                return nil
            },
            {
                guard active(front.processID), allowed() else { return .changed }
                NSWorkspace.shared.open(
                    [url], withApplicationAt: URL(filePath: browser), configuration: .init()
                ) { app, error in
                    guard error == nil, let app, app.bundleIdentifier == bundle, app.bundleURL?.path == browser,
                          !app.isTerminated else { return arrival.finish(nil) }
                    arrival.finish(app.processIdentifier)
                }
                return .done
            }
        )
        guard result == .done else { return .refused(result) }
        return await confirm(arrival, from: front, on: mac, while: allowed)
    }

    @MainActor
    private func confirm(
        _ arrival: DesktopArrival,
        from front: FrontApp,
        on mac: HostSessionController,
        while allowed: @Sendable () -> Bool
    ) async -> DesktopApplications.Result {
        let deadline = ContinuousClock.now + .seconds(8)
        while allowed(), ContinuousClock.now < deadline {
            if arrival.state == .failed { return .refused(.failed) }
            guard mac.ask.isOn, mac.currentInputBlock == nil, mac.activeSessionID == nil,
                  !mac.ask.services.assistant.showOnly else { return .refused(.stopped) }
            if let now = mac.frontmostAppObserver.frontApp() {
                if now.app.bundleID.value == bundle, now.opensWebPages, now.canAsk {
                    if arrival.state == .opened(now.processID) { return .arrived(now) }
                } else if now != front { return .refused(.changed) }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return .refused(.unconfirmed)
    }
}

extension DesktopAsk.Request {
    func permission(on mac: HostSessionController, image: Bool = false) -> @Sendable () -> Bool {
        let active = mac.ask.services.applications.isFrontmost
        let power = mac.power.powerControlPort
        let access = mac.accessibilityChecker
        let screen = mac.screenRecordingChecker
        return { [allowed, front] in
            allowed() && active(front.processID) && access.isAccessibilityTrusted()
                && access.canControl(.app(bundleID: front.app.bundleID.value))
                && !power.isScreenLockedForInput() && !power.isSecureEventInputEnabled()
                && (!image || screen.isScreenRecordingGranted())
        }
    }

    func move(_ scroll: WindowScroll, on mac: HostSessionController) async -> AskEnd {
        let valid = permission(on: mac)
        let result = await mac.inputEngine.performLocalAction(
            in: front.app.bundleID.value,
            while: valid,
            unless: { scroll.isCurrent(while: valid) ? nil : .changed },
            {
                do {
                    try scroll.apply(while: valid)
                    return .done
                } catch { return .unconfirmed }
            }
        )
        guard result == .done else { return result }
        return await scroll.confirmed(while: valid) ? .done : .unconfirmed
    }
}
