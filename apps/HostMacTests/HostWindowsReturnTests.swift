import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@Suite("Host Windows Return", .timeLimit(.minutes(1)))
@MainActor
struct HostWindowsReturnTests {
    private static let moved = CGRect(x: 200, y: 300, width: 640, height: 700)

    @Test("A window that macOS moves on a locked Mac goes back after the unlock [control:host-windows-locked-move]")
    func moveOnTheLockedMacIsNoMoveByAPerson() async throws {
        let mac = try await startLockedReturn()
        mac.port.change(1) { $0.frame = Self.moved }
        try await unlock(mac)
        try await waitUntilMain(timeout: .seconds(20)) { mac.port.frame(1) == WindowMac.frame(x: 10) }
        await mac.harness.stop()
    }

    @Test("A window that a person moved while Vetro was off stays after an unlock [control:host-windows-restart]")
    func moveWhileHostingWasOffIsAMoveByAPerson() async throws {
        let mac = try await startLockedReturn()
        let controller = mac.harness.controller
        await controller.stopHosting()
        mac.harness.powerPort.setScreenLocked(false)
        try await controller.startHosting()
        mac.port.change(1) { $0.frame = Self.moved }

        mac.harness.powerPort.setScreenLocked(true)
        await controller.handleObservedScreenLockChange(true)
        try await unlock(mac)
        try await waitUntilMain(timeout: .seconds(20)) {
            controller.windows.arranger.sessionsWithMovedWindows.isEmpty
        }
        #expect(mac.port.frame(1) == Self.moved)
        await mac.harness.stop()
    }

    private func startLockedReturn() async throws -> WindowMac {
        let mac = try await WindowMac.start()
        let controller = mac.harness.controller
        let board = try await mac.board()
        #expect(try await mac.arrange(.one(mac.identity(1, in: board))) == .done)
        mac.harness.powerPort.setScreenLocked(true)
        await controller.handleObservedScreenLockChange(true)
        await mac.harness.client.close()
        try await waitUntilMain(timeout: .seconds(20)) { !controller.windows.epochsOfLockedReturns.isEmpty }
        return mac
    }

    private func unlock(_ mac: WindowMac) async throws {
        mac.harness.powerPort.setScreenLocked(false)
        await mac.harness.controller.handleObservedScreenLockChange(false)
    }
}
