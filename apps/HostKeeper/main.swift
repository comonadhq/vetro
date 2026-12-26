import AppKit
import Foundation

private let hostURL = Bundle.main.bundleURL
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
private let startTime: Duration = .seconds(20)

private func openHost() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.addsToRecentItems = false
    NSWorkspace.shared.openApplication(at: hostURL, configuration: configuration)
}

private func waitUntilHeld(_ lockURL: URL) async {
    let deadline = ContinuousClock.now + startTime
    while ContinuousClock.now < deadline, !HostRunLock.isHeld(at: lockURL) {
        try? await Task.sleep(for: .milliseconds(200))
    }
}

if let helper = BlackScreensHelper(arguments: CommandLine.arguments) {
    await helper.run()
}

if let helper = OnlyThisDisplayHelper(arguments: CommandLine.arguments) {
    await helper.run()
}

guard let hostIdentifier = Bundle(url: hostURL)?.bundleIdentifier else {
    exit(EXIT_SUCCESS)
}

private let lockURL = HostRunLock.defaultURL(bundleIdentifier: hostIdentifier)
private var policy = HostKeeperPolicy(isHostRunning: HostRunLock.isHeld(at: lockURL))

while let end = HostRunLock.waitForEnd(at: lockURL) {
    guard FileManager.default.fileExists(atPath: hostURL.path(percentEncoded: false)) else {
        exit(EXIT_SUCCESS)
    }
    switch policy.action(after: end, now: .now) {
    case let .lookAgain(delay):
        try? await Task.sleep(for: delay)
    case let .open(delay):
        if delay > .zero {
            try? await Task.sleep(for: delay)
            guard !HostRunLock.isHeld(at: lockURL), HostRunLock.waitForEnd(at: lockURL) == .fault else {
                continue
            }
        }
        HostRunLock.clearQuitMark(at: lockURL)
        openHost()
        await waitUntilHeld(lockURL)
    }
}

exit(EXIT_FAILURE)
