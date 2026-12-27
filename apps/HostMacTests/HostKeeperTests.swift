import Foundation
import ServiceManagement
import Testing
@testable import VetroHost

@Suite("Host Keeper, Run Lock and Login Item")
struct HostKeeperTests {
    @Test("A fault opens the Mac app at once, then after longer waits, with no last try [control:host-keeper-delays]")
    func faultsOpenTheAppWithLongerWaits() {
        var policy = HostKeeperPolicy(isHostRunning: false)
        let start = ContinuousClock.now
        let firstStart = policy.action(after: .fault, now: start)

        let quickFaults = (0 ..< 6).map { policy.action(after: .fault, now: start + .seconds($0)) }
        let afterQuietTime = policy.action(after: .fault, now: start + .seconds(700))

        #expect(firstStart == .open(after: .zero))
        #expect(quickFaults == [0, 5, 15, 30, 60, 60].map { .open(after: .seconds($0)) })
        #expect(afterQuietTime == .open(after: .zero))
    }

    @Test("A quit stays closed, and a sign-in opens the Mac app after a quit [control:host-keeper-quit]")
    func quitStaysClosed() {
        let now = ContinuousClock.now
        var atSignIn = HostKeeperPolicy(isHostRunning: false)
        var duringTheSetup = HostKeeperPolicy(isHostRunning: true)

        let afterSignIn = atSignIn.action(after: .quit, now: now)
        let afterLaterQuit = atSignIn.action(after: .quit, now: now)
        let afterQuitOfTheRunningApp = duringTheSetup.action(after: .quit, now: now)

        #expect(afterSignIn == .open(after: .zero))
        #expect(afterLaterQuit == .lookAgain(after: .seconds(10)))
        #expect(afterQuitOfTheRunningApp == .lookAgain(after: .seconds(10)))
    }

    @Test("The lock tells a quit from a fault, and only one holder has it [control:host-run-lock]")
    func lockTellsAQuitFromAFault() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-lock-\(UUID().uuidString)")
        let url = folder.appending(path: HostRunLock.fileName)
        var holder = HostRunLock.hold(at: url)
        let firstHolds = holder != nil
        let second = HostRunLock.hold(at: url, tries: 1)
        let heldWhileRunning = HostRunLock.isHeld(at: url)
        holder = nil
        let afterFault = HostRunLock.waitForEnd(at: url)

        holder = HostRunLock.hold(at: url)
        holder?.markQuit()
        holder = nil
        let afterQuit = HostRunLock.waitForEnd(at: url)
        HostRunLock.clearQuitMark(at: url)
        let afterAStartThatFailed = HostRunLock.waitForEnd(at: url)

        #expect(firstHolds)
        #expect(second == nil)
        #expect(heldWhileRunning)
        #expect(afterFault == .fault)
        #expect(afterQuit == .quit)
        #expect(afterAStartThatFailed == .fault)
        #expect(!HostRunLock.isHeld(at: url))
        try FileManager.default.removeItem(at: folder)
    }

    @Test(
        "A link in the place of the lock goes away, and its file keeps its bytes [control:host-run-lock-link]",
        arguments: [true, false]
    )
    func linkInThePlaceOfTheLockGoesAway(isSymbolic: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let personalFile = folder.appending(path: "letter.txt")
        try Data("Dear friend".utf8).write(to: personalFile)
        let url = folder.appending(path: HostRunLock.fileName)
        if isSymbolic {
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: personalFile)
        } else {
            try FileManager.default.linkItem(at: personalFile, to: url)
        }

        let holder = HostRunLock.hold(at: url, tries: 1)
        holder?.markQuit()

        #expect(HostRunLock.isHeld(at: url))
        #expect(try String(contentsOf: personalFile, encoding: .utf8) == "Dear friend")
        #expect(try String(contentsOf: url, encoding: .utf8) == "quit")
        #expect(holder != nil)
        try FileManager.default.removeItem(at: folder)
    }

    @Test("A program that the Mac app starts does not keep the lock [control:host-run-lock-child]")
    func childDoesNotKeepTheLock() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-lock-\(UUID().uuidString)")
        let url = folder.appending(path: HostRunLock.fileName)
        var holder = HostRunLock.hold(at: url)
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()

        holder = nil

        #expect(holder == nil)
        #expect(!HostRunLock.isHeld(at: url))
        child.terminate()
        try FileManager.default.removeItem(at: folder)
    }

    @MainActor
    @Test("The helper replaces the earlier login item, and a failure keeps the earlier one [control:host-login-item]")
    func helperReplacesTheEarlierItem() throws {
        let earlier = StubLoginItem(status: .enabled)
        let keeper = StubLoginItem(status: .notRegistered)
        let replaced = try SystemLaunchAtStartupManager(keeper: keeper, earlierItem: earlier).setEnabled(true)

        let kept = StubLoginItem(status: .enabled)
        let refused = StubLoginItem(status: .notRegistered, fails: true)
        let failing = SystemLaunchAtStartupManager(keeper: refused, earlierItem: kept)
        #expect(throws: LaunchAtStartupError.self) { try failing.setEnabled(true) }

        let waiting = StubLoginItem(status: .notRegistered, statusAfterRegister: .requiresApproval, fails: true)
        let stillNeeded = StubLoginItem(status: .enabled)
        let waitingManager = SystemLaunchAtStartupManager(keeper: waiting, earlierItem: stillNeeded)
        let approval = try waitingManager.setEnabled(true)
        let earlierDuringApproval = stillNeeded.status
        waiting.allow()
        let allowed = waitingManager.refreshStatus()

        #expect(replaced == .enabled)
        #expect(earlier.status == .notRegistered)
        #expect(kept.status == .enabled)
        #expect(approval == .requiresApproval)
        #expect(earlierDuringApproval == .enabled)
        #expect(allowed == .enabled)
        #expect(stillNeeded.status == .notRegistered)
    }
}

private final class StubLoginItem: LoginItemService {
    private(set) var status: SMAppService.Status
    private let statusAfterRegister: SMAppService.Status
    private let fails: Bool

    init(
        status: SMAppService.Status,
        statusAfterRegister: SMAppService.Status = .enabled,
        fails: Bool = false
    ) {
        self.status = status
        self.statusAfterRegister = statusAfterRegister
        self.fails = fails
    }

    func register() throws {
        if fails {
            if statusAfterRegister == .requiresApproval {
                status = .requiresApproval
            }
            throw CocoaError(.featureUnsupported)
        }
        status = statusAfterRegister
    }

    func unregister() throws {
        status = .notRegistered
    }

    func allow() {
        status = .enabled
    }
}
