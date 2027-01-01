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

private func reopen(_ bundle: URL, after app: pid_t, lockURL: URL) async -> Bool {
    let deadline = ContinuousClock.now + startTime
    while true {
        let answer = hostReopenAnswer(
            isOldAppGone: getppid() != app,
            isLockHeld: HostRunLock.isHeld(at: lockURL),
            isLate: ContinuousClock.now > deadline
        )
        switch answer {
        case .wait:
            try? await Task.sleep(for: .milliseconds(100))
        case .leave:
            return false
        case .open:
            HostRunLock.clearQuitMark(at: lockURL)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            return await (try? NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)) != nil
        }
    }
}

if let helper = BlackScreensHelper(arguments: CommandLine.arguments) {
    await helper.run()
}

if let helper = OnlyThisDisplayHelper(arguments: CommandLine.arguments) {
    await helper.run()
}

private let job = HostKeeperJob(arguments: CommandLine.arguments)

if job == .readScreenAccess {
    exit(CGPreflightScreenCaptureAccess() ? EXIT_SUCCESS : EXIT_FAILURE)
}

if case let .clearCopy(copy, life) = job {
    try? await Task.sleep(for: .seconds(life))
    copy.clear()
    exit(EXIT_SUCCESS)
}

guard let hostIdentifier = Bundle(url: hostURL)?.bundleIdentifier else {
    exit(EXIT_SUCCESS)
}

private let lockURL = HostRunLock.defaultURL(bundleIdentifier: hostIdentifier)

if case let .reopen(bundle, app) = job {
    guard Bundle(url: bundle)?.bundleIdentifier == hostIdentifier,
          await reopen(bundle, after: app, lockURL: lockURL)
    else {
        exit(EXIT_FAILURE)
    }
    exit(EXIT_SUCCESS)
}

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
