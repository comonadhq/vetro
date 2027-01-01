import AppKit
import Foundation

struct HostAppMover {
    let isOwn: (URL) async -> Bool
    let copy: (URL) async -> Bool
    let open: @MainActor (URL) -> Bool

    @MainActor
    func perform(_ move: HostAppMove) async -> Bool {
        switch move {
        case let .openInstalled(app):
            guard await isOwn(app) else {
                return false
            }
            return open(app)
        case let .copy(app):
            if await !isOwn(app), await !copy(app) {
                return false
            }
            return open(app)
        }
    }
}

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
        let place = Self.place(of: bundle, in: HostAppFolders())
        guard let keeper else {
            return Self(place: place)
        }
        let call = HostKeeperCall(executableURL: keeper)
        return Self(
            place: place,
            readScreenAccessInANewStart: { await call.status(of: .readScreenAccess) == EXIT_SUCCESS },
            reopen: { quit(after: call, opening: bundle.bundleURL) },
            move: { move in
                let mover = HostAppMover(
                    isOwn: { await HostAppCopy.isOwn($0) },
                    copy: { await HostAppCopy.make(of: bundle.bundleURL, at: $0) },
                    open: { quit(after: call, opening: $0) }
                )
                return await mover.perform(move)
            }
        )
    }

    static func place(of bundle: Bundle, in folders: HostAppFolders) -> HostAppPlace {
        let files = FileManager.default
        return hostAppPlace(
            of: bundle.bundleURL,
            folders: folders,
            canWriteShared: files.isWritableFile(atPath: folders.shared.path(percentEncoded: false)),
            isOwnCopy: {
                Bundle(url: $0)?.bundleIdentifier == bundle.bundleIdentifier && HostAppCopy.isIntactOwnCopy($0)
            },
            isTaken: { files.fileExists(atPath: $0.path(percentEncoded: false)) }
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
