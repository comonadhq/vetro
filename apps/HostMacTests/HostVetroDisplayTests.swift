import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Vetro Display")
@MainActor
struct HostVetroDisplayTests {
    @Test("The end of a display that is not on the screen keeps the picture [control:host-vetro-off-unseen]")
    func endOfAnUnseenDisplayKeepsThePicture() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await ask(harness, width: 1920)
        let window = try await firstWindow(harness)
        for choice in [ControlMessageChoice.display(2), .window(window)] {
            _ = try await ask(harness, width: 1920)
            let shown = try await harness.requestSurface(choice.message)
            let off = try await harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
            #expect(off.surface == shown.surface)
            #expect(off.surfaceRevision == shown.surfaceRevision)
            #expect(off.rejection == nil)
        }
        #expect(await harness.virtualDisplays.releaseCount == 2)
    }

    private enum ControlMessageChoice {
        case display(UInt32)
        case window(WindowIdentity)

        func message(_ request: UUID) -> ControlMessage {
            switch self {
            case let .display(id): .selectDisplay(requestID: request, displayID: id)
            case let .window(identity): .focusWindow(requestID: request, identity: identity)
            }
        }
    }

    private func firstWindow(_ harness: BiometricUnlockTestHarness) async throws -> WindowIdentity {
        try await harness.send(.listWindows(requestID: UUID()))
        let windows = try await harness.awaitMessage { message -> [WindowDescriptor]? in
            guard case let .windowList(_, _, windows) = message else { return nil }
            return windows
        }
        return try #require(windows.first?.identity)
    }

    private static let external = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)

    private static func configure(_ request: UUID, width: UInt32) throws -> ControlMessage {
        let viewport = try ViewportPixels(width: width, height: 1200)
        return .configureVirtualDisplay(
            requestID: request,
            request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
        )
    }

    private func ask(_ harness: BiometricUnlockTestHarness, width: UInt32) async throws -> SurfaceOutcome {
        let request = UUID()
        try await harness.send(Self.configure(request, width: width))
        return try await harness.answer(to: request)
    }

    private func start() async throws -> BiometricUnlockTestHarness {
        let window = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: nil,
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            scaleFactor: 2
        )
        return try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [
                DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2),
                Self.external
            ],
            windows: [window]
        )
    }
}
