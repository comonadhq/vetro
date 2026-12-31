import AppKit
import Foundation

struct HostSetupServices {
    var place = HostAppPlace.applications
    var readScreenAccessInANewStart: @Sendable () async -> Bool = { false }
    var reopen: @MainActor () -> Bool = { false }
    var move: @MainActor (HostAppMove) async -> Bool = { _ in false }
    var showWindow: @MainActor () -> Void = {}
    var stepAside: @MainActor () -> Void = {}

    @MainActor
    static func live(
        bundle: Bundle = .main,
        keeper: URL? = SystemLaunchAtStartupManager.keeperBundle?.executableURL
    ) -> Self {
        let place = hostAppPlace(
            of: bundle.bundleURL,
            folders: HostAppFolders(),
            canWriteShared: FileManager.default
                .isWritableFile(atPath: HostAppFolders().shared.path(percentEncoded: false)),
            isInstalled: { Bundle(url: $0)?.bundleIdentifier == bundle.bundleIdentifier }
        )
        guard let keeper else {
            return Self(place: place)
        }
        let call = HostKeeperCall(executableURL: keeper)
        return Self(
            place: place,
            readScreenAccessInANewStart: { await call.status(of: .readScreenAccess) == EXIT_SUCCESS },
            reopen: { quit(after: call, opening: bundle.bundleURL) },
            move: { move in
                switch move {
                case let .openInstalled(copy):
                    guard await HostAppCopy.isOwn(copy) else {
                        return false
                    }
                    return quit(after: call, opening: copy)
                case let .copy(target):
                    guard await HostAppCopy.make(of: bundle.bundleURL, at: target) else {
                        return false
                    }
                    return quit(after: call, opening: target)
                }
            }
        )
    }

    @MainActor
    private static func quit(after call: HostKeeperCall, opening app: URL) -> Bool {
        let job = HostKeeperJob.reopen(bundle: app, after: ProcessInfo.processInfo.processIdentifier)
        guard call.start(job) else {
            return false
        }
        RunLoop.main.perform {
            MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
        }
        return true
    }
}
