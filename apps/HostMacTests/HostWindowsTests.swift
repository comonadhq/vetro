import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@Suite("Host Windows", .timeLimit(.minutes(1)))
@MainActor
struct HostWindowsTests {
    @Test("The list has each window front to back with its display and the shown layout [control:host-windows-list]")
    func listsTheWindows() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }

        let board = try await mac.board()
        #expect(board.windows.map(\.window.title) == ["Inbox", "Apple", "Notes"])
        #expect(board.windows.map(\.displayID) == [1, 1, 2])
        #expect(board.layout == .none)

        #expect(try await mac.arrange(.one(mac.identity(2, in: board))) == .done)
        #expect(try await mac.board().layout == .one(2))
    }

    @Test("Two windows share the shown display, and the first app comes to the front [control:host-windows-arrange]")
    func arrangesTheWindows() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }

        let board = try await mac.board()
        let two = try WindowArrangement.two(mac.identity(3, in: board), mac.identity(1, in: board))
        #expect(try await mac.arrange(two) == .done)
        #expect(mac.port.frame(3) == CGRect(x: 0, y: 39, width: 864, height: 1078))
        #expect(mac.port.frame(1) == CGRect(x: 864, y: 39, width: 864, height: 1078))
        #expect(mac.activated.processIDs == [103])
    }

    @Test("A locked Mac and stopped sharing send no window name and move nothing [control:host-windows-blocked]")
    func blockedMacSendsNoNames() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let one = try await WindowArrangement.one(mac.identity(1, in: mac.board()))

        mac.harness.powerPort.setScreenLocked(true)
        #expect(try await mac.list() == .blocked(.screenLocked))
        #expect(try await mac.oldList().isEmpty)
        #expect(try await mac.arrange(one) == .blocked(.screenLocked))
        mac.harness.powerPort.setScreenLocked(false)

        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
        #expect(try await mac.list() == .blocked(.sharingStopped))
        #expect(try await mac.oldList().isEmpty)
        #expect(try await mac.arrange(one) == .blocked(.sharingStopped))
        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = false
        #expect(try await mac.oldList().map(\.title) == ["Notes", "Inbox", "Apple"])
        #expect(mac.port.effects.isEmpty)
    }

    @Test("View-Only shows the list and moves nothing [control:host-windows-view-only]")
    func viewOnlyMovesNothing() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }

        await mac.harness.controller.setViewOnly(true)
        let board = try await mac.board()
        #expect(board.windows.count == 3)
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .blocked(.viewOnly))
        #expect(mac.port.effects.isEmpty)
    }

    @Test("A password field stops no move")
    func passwordFieldStopsNoMove() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let board = try await mac.board()
        mac.harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .done)
    }

    @Test("Control that goes away between two windows stops the move and names the reason", arguments: [
        InputBlockReason.viewOnly, .accessibilityMissing, .screenLocked, .sharingStopped
    ])
    func lostControlDuringAMove(reason: InputBlockReason) async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let board = try await mac.board()
        let gate = mac.harness.controller.care.authorityGate
        let checker = mac.harness.accessibilityChecker
        let power = mac.harness.powerPort
        let controller = mac.harness.controller
        mac.port.onWrite { count in
            guard count == 2 else {
                return
            }
            switch reason {
            case .accessibilityMissing: checker.setTrusted(false)
            case .screenLocked: power.setScreenLocked(true)
            case .sharingStopped:
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated { controller.surfaceState.isCaptureSuppressedByUserStop = true }
                }
            default: gate.disarm()
            }
        }
        let two = try WindowArrangement.two(mac.identity(1, in: board), mac.identity(2, in: board))
        #expect(try await mac.arrange(two) == .blocked(reason))
        #expect(mac.port.frame(2) == WindowMac.frame(x: 400))
    }

    @Test("A name from an old list or a display that does not show moves nothing [control:host-windows-stale]")
    func staleRequestMovesNothing() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let old = try await mac.board()
        let board = try await mac.board()

        #expect(try await mac.arrange(.one(mac.identity(1, in: old))) == .refused(.windowGone, windowID: 1))
        #expect(try await mac.arrange(.one(mac.identity(1, in: board)), on: 2) == .displayGone)
        #expect(mac.port.effects.isEmpty)
    }

    @Test("A list that waits loses its names when the Mac locks or the sharing stops [control:host-windows-send]")
    func waitingListLosesItsNames() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let permit = mac.harness.controller.makeWindowListSendAuthorization()
        #expect(sendsNames(permit))
        mac.harness.powerPort.setScreenLocked(true)
        #expect(!sendsNames(permit))
        mac.harness.powerPort.setScreenLocked(false)
        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
        #expect(!sendsNames(permit))
    }

    @Test("The end of the Session puts the windows back [control:host-windows-return]")
    func sessionEndReturnsTheWindows() async throws {
        let mac = try await WindowMac.start()
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .done)
        await mac.harness.client.close()
        try await waitUntilMain { mac.port.frame(1) == WindowMac.frame(x: 10) }
        await mac.harness.stop()
    }

    @Test("A window that a person moved on the Vetro Display goes back at the end [control:host-windows-moved-inside]")
    func windowMovedOnTheVetroDisplayGoesBack() async throws {
        let mac = try await WindowMac.start()
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        #expect(try await mac.arrange(.bringHere(mac.identity(1, in: board)), on: 777) == .done)
        mac.port.change(1) { $0.frame = CGRect(x: 3660, y: 200, width: 300, height: 400) }
        await mac.harness.client.close()
        try await waitUntilMain(timeout: .seconds(20)) { mac.port.frame(1) == WindowMac.frame(x: 10) }
        await mac.harness.stop()
    }

    @Test("A Vetro Display that goes away first gives its windows back [control:host-windows-display-off]")
    func vetroDisplayGivesItsWindowsBack() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        #expect(try await mac.arrange(.bringHere(mac.identity(1, in: board)), on: 777) == .done)
        #expect(mac.port.frame(1) != WindowMac.frame(x: 10))
        let atRelease = Mutex<CGRect?>(nil)
        let port = mac.port
        await mac.harness.virtualDisplays.setBeforeReleaseHook {
            atRelease.withLock { $0 = port.frame(1) }
        }
        _ = try await mac.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
        #expect(atRelease.withLock(\.self) == WindowMac.frame(x: 10))
    }

    @Test("A new shape of the Vetro Display gets the same layout again [control:host-windows-again]", arguments: [1, 2])
    func newShapeKeepsTheLayout(windowCount: Int) async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        let first = try mac.identity(1, in: board)
        let layout = try windowCount == 1 ? WindowArrangement.one(first) : .two(first, mac.identity(2, in: board))
        #expect(try await mac.arrange(layout, on: 777) == .done)
        try await mac.showVetroDisplay(width: 2556, height: 1179)
        let wide = try #require(mac.displays.list.last)
        #expect(wide.visible.width > wide.visible.height)
        let frames = WindowPlacement.frames(for: layout, in: wide)
        try await waitUntilMain { mac.port.frame(1) == frames.first }
        try await waitUntilMain { windowCount == 1 || mac.port.frame(2) == frames.last }
    }

    @Test("View-Only that turns on while the Vetro Display changes its shape moves nothing")
    func lateShapeMovesNothingInViewOnly() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board)), on: 777) == .done)
        let effects = mac.port.effects.count
        let late = mac.displays.list
        try await mac.showVetroDisplay(width: 2556, height: 1179)
        let wide = mac.displays.list
        mac.displays.list = late
        await mac.harness.controller.setViewOnly(true)
        mac.displays.list = wide
        try await Task.sleep(for: .milliseconds(400))
        #expect(mac.port.effects.count == effects)
    }

    @Test("A Mac that was locked at the end of the Session puts the windows back later [control:host-windows-unlock]")
    func lockedMacReturnsAfterTheUnlock() async throws {
        let mac = try await WindowMac.start()
        let controller = mac.harness.controller
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .done)
        mac.harness.powerPort.setScreenLocked(true)
        await controller.handleObservedScreenLockChange(true)
        await mac.harness.client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(mac.port.frame(1) != WindowMac.frame(x: 10))

        mac.harness.powerPort.setScreenLocked(false)
        await controller.handleObservedScreenLockChange(false)
        try await waitUntilMain { mac.port.frame(1) == WindowMac.frame(x: 10) }
        await mac.harness.stop()
    }

    @Test("A window with no answer in each try stays, and its record goes away [control:host-windows-forget]")
    func slowWindowIsForgotten() async throws {
        let mac = try await WindowMac.start()
        let arranger = mac.harness.controller.windows.arranger
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .done)
        let placed = mac.port.frame(1)
        #expect(arranger.sessionsWithMovedWindows.count == 1)
        mac.port.change(1) { $0.isSilent = true }
        await mac.harness.client.close()
        try await waitUntilMain(timeout: .seconds(20)) { arranger.sessionsWithMovedWindows.isEmpty }
        #expect(mac.port.frame(1) == placed)
        await mac.harness.stop()
    }

    @Test("A display that comes back some seconds after the unlock gets its window [control:host-windows-late-display]")
    func lateDisplayAfterTheUnlock() async throws {
        let mac = try await WindowMac.start()
        let controller = mac.harness.controller
        let board = try await mac.board()
        #expect(try await mac.arrange(.bringHere(mac.identity(3, in: board))) == .done)
        #expect(mac.port.frame(3) != WindowMac.frame(x: 2000))
        mac.harness.powerPort.setScreenLocked(true)
        await controller.handleObservedScreenLockChange(true)
        await mac.harness.client.close()
        try await waitUntilMain(timeout: .seconds(20)) { controller.activeSessionID == nil }

        let desk = mac.displays.list.removeLast()
        mac.displays.late = LateDisplay(area: desk, missingReads: 2)
        mac.harness.powerPort.setScreenLocked(false)
        await controller.handleObservedScreenLockChange(false)
        try await waitUntilMain(timeout: .seconds(20)) { mac.port.frame(3) == WindowMac.frame(x: 2000) }
        await mac.harness.stop()
    }

    @Test("The return needs no control, and a slow window goes back when the display is already gone")
    func slowWindowGoesBackInViewOnly() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        let two = try WindowArrangement.two(mac.identity(1, in: board), mac.identity(2, in: board))
        #expect(try await mac.arrange(two, on: 777) == .done)
        mac.port.change(1) { $0.isSilent = true }
        _ = try await mac.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
        await mac.harness.controller.setViewOnly(true)
        #expect(mac.port.frame(2) == WindowMac.frame(x: 400))
        mac.displays.list.removeAll { $0.displayID == 777 }
        mac.port.change(1) {
            $0.isSilent = false
            $0.frame = CGRect(x: 0, y: 39, width: 640, height: 1078)
        }
        try await waitUntilMain(timeout: .seconds(20)) { mac.port.frame(1) == WindowMac.frame(x: 10) }
    }

    @Test("A Vetro Display that goes off on a locked Mac gives its windows back after the unlock")
    func lockedDisplayGivesBackInTheSession() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.showVetroDisplay(width: 1179, height: 2556)
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board)), on: 777) == .done)
        mac.harness.powerPort.setScreenLocked(true)
        await mac.harness.controller.handleObservedScreenLockChange(true)
        _ = try await mac.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
        mac.port.change(1) { $0.frame = CGRect(x: 0, y: 39, width: 640, height: 1078) }
        mac.harness.powerPort.setScreenLocked(false)
        await mac.harness.controller.handleObservedScreenLockChange(false)
        try await waitUntilMain { mac.port.frame(1) == WindowMac.frame(x: 10) }
    }

    @Test("A screen frame of AppKit becomes a frame from the top of the first display")
    func flipsAppKitFrames() {
        let second = CGRect(x: -701, y: 1169, width: 3360, height: 1890)
        #expect(SystemDisplayAreas.flipped(second, top: 1169) == CGRect(x: -701, y: -1890, width: 3360, height: 1890))
    }

    private func sendsNames(_ permit: ControlSendAuthorization) -> Bool {
        let choice = Mutex(false)
        permit.performSelectedSubmit { isPrimary in choice.withLock { $0 = isPrimary } }
        return choice.withLock(\.self)
    }
}

@MainActor
private final class ActivatedApps {
    var processIDs: [Int32] = []
}

private struct LateDisplay {
    let area: DisplayArea
    var missingReads: Int
}

private final class FakeDisplayAreas: DisplayAreaReading {
    var list: [DisplayArea]
    var late: LateDisplay?

    init(_ list: [DisplayArea]) {
        self.list = list
    }

    func areas() -> [DisplayArea] {
        guard let late else {
            return list
        }
        if late.missingReads > 0 {
            self.late?.missingReads -= 1
        } else {
            list.append(late.area)
            self.late = nil
        }
        return list
    }
}

@MainActor
private struct WindowMac {
    let harness: BiometricUnlockTestHarness
    let port: FakeWindows
    let displays: FakeDisplayAreas
    let activated: ActivatedApps

    static func start() async throws -> Self {
        let port = FakeWindows([
            FakeWindows.Window(id: 1, processID: 101, title: "Inbox", frame: frame(x: 10)),
            FakeWindows.Window(id: 2, processID: 102, title: "Apple", frame: frame(x: 400)),
            FakeWindows.Window(id: 3, processID: 103, title: "Notes", frame: frame(x: 2000)),
            FakeWindows.Window(id: 4, processID: 104, title: "Not in the picture list", frame: frame(x: 20))
        ])
        let displays = FakeDisplayAreas([
            area(1, CGRect(x: 0, y: 0, width: 1728, height: 1117)),
            area(2, CGRect(x: 1728, y: 0, width: 1920, height: 1080))
        ])
        let activated = ActivatedApps()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [
                DisplayDescriptor(id: 1, name: "Built-in", width: 3456, height: 2234, scaleFactor: 2),
                DisplayDescriptor(id: 2, name: "Desk", width: 3840, height: 2160, scaleFactor: 2)
            ],
            windows: [entry(3, "Notes"), entry(1, "Inbox"), entry(2, "Apple")],
            productivityServices: HostProductivityServices(windows: HostWindowServices(
                port: port,
                displays: displays,
                activate: { activated.processIDs.append($0) }
            ))
        )
        _ = try await harness.awaitNextSurfaceOutcome()
        return Self(harness: harness, port: port, displays: displays, activated: activated)
    }

    static func frame(x: CGFloat) -> CGRect {
        CGRect(x: x, y: 100, width: 600, height: 450)
    }

    func list() async throws -> WindowBoardAnswer {
        let id = UUID()
        try await harness.send(.windows(.list(requestID: id)))
        return try await harness.awaitMessage { message in
            if case .windows(.listed(id, let answer)) = message { answer } else { nil }
        }
    }

    func oldList() async throws -> [WindowDescriptor] {
        let id = UUID()
        try await harness.send(.listWindows(requestID: id))
        return try await harness.awaitMessage { message in
            if case .windowList(id, _, let windows) = message { windows } else { nil }
        }
    }

    func board() async throws -> WindowBoard {
        guard case let .board(board) = try await list() else {
            throw ProtocolError.truncatedFrame
        }
        return board
    }

    func arrange(_ arrangement: WindowArrangement, on displayID: UInt32 = 1) async throws -> WindowArrangeOutcome {
        let id = UUID()
        try await harness.send(.windows(.arrange(requestID: id, displayID: displayID, arrangement)))
        return try await harness.awaitMessage { message in
            if case .windows(.arranged(id, let outcome)) = message { outcome } else { nil }
        }
    }

    func identity(_ id: UInt32, in board: WindowBoard) throws -> WindowIdentity {
        try #require(board.windows.first { $0.window.identity.windowID == id }).window.identity
    }

    func showVetroDisplay(width: UInt32, height: UInt32) async throws {
        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: width, height: height),
            aspect: .viewport
        )
        let mode = RetinaDisplayMode.resolve(request)
        displays.list.removeAll { $0.displayID == 777 }
        displays.list.append(Self.area(777, CGRect(
            x: 3648,
            y: 0,
            width: Double(mode.pointWidth),
            height: Double(mode.pointHeight)
        )))
        _ = try await harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }
    }

    private static func area(_ id: UInt32, _ frame: CGRect) -> DisplayArea {
        DisplayArea(
            displayID: id,
            uuid: UUID(),
            frame: frame,
            visible: CGRect(x: frame.minX, y: frame.minY + 39, width: frame.width, height: frame.height - 39)
        )
    }

    private static func entry(_ id: UInt32, _ title: String) throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: id, ownerPID: 100 + Int32(id), catalogRevision: 1),
                title: title,
                applicationName: "App \(id)",
                bundleID: "com.example.app\(id)",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 10, y: 100, width: 600, height: 450),
            scaleFactor: 2
        )
    }
}
