import CapturePipeline
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
final class ActivatedApps {
    var processIDs: [Int32] = []
}

struct LateDisplay {
    let area: DisplayArea
    var missingReads: Int
}

final class FakeDisplayAreas: DisplayAreaReading {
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
struct WindowMac {
    let harness: BiometricUnlockTestHarness
    let port: FakeWindows
    let displays: FakeDisplayAreas
    let activated: ActivatedApps

    static func start(waits: HostWaits = .short) async throws -> Self {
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
            )),
            waits: waits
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
