import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
extension SessionPhone {
    static func start(
        wantsVetroDisplay: Bool,
        isLocked: Bool = false,
        reconnects: Bool = false
    ) async throws -> Self {
        let phone = try await start(isLocked: isLocked, reconnects: reconnects)
        if wantsVetroDisplay {
            var choice = DeviceDisplayChoice.firstUse(isPad: false)
            choice.isOn = true
            DeviceDisplayPreference.save(choice, hostKey: phone.studio.publicKeyHex, to: phone.defaults)
        }
        return phone
    }

    func nextMacHasAnOlderApp() throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        try shelf.answerNext(with: TestVideoEncoderHelper.makeWelcomeAndInitialSurfaceFrames(
            hostName: "Mac",
            display: display,
            features: .v1Baseline.subtracting([.biometricLockScreenUnlock, .inputBlockReasons])
        ))
    }

    func openSessionWithWindows() async throws {
        store.openMac(studio)
        try await waitForList()
        try await answerList([window(501, "Notes", app: "Editor", revision: 1)], revision: 1)
        try await wait("the windows") { store.firstScreen.windows[studio.publicKeyHex] != nil }
    }

    func window(_ id: UInt32, _ title: String, app: String, revision: UInt64) throws -> WindowDescriptor {
        try WindowDescriptor(
            identity: WindowIdentity(windowID: id, ownerPID: 9, catalogRevision: revision),
            title: title,
            applicationName: app,
            bundleID: "com.example.\(app.lowercased())",
            availability: .visible
        )
    }

    func lockState(isLocked: Bool) -> ControlMessage {
        .hostLockState(HostLockStatePayload(
            isScreenLocked: isLocked,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        ))
    }

    func waitForList() async throws {
        try await wait("the request for the windows") { store.displayFocusState.pendingWindowListRequestID != nil }
        try await wait("the picture") { store.readyInputSurfaceRevision != nil }
    }

    func answerList(_ windows: [WindowDescriptor], revision: UInt64) async throws {
        let id = try #require(store.displayFocusState.pendingWindowListRequestID)
        try await receive(.windowList(requestID: id, catalogRevision: revision, windows: windows))
    }

    func answerFocus(rejection: SurfaceRejectionReason?) async throws {
        let id = try #require(store.displayFocusState.pendingRequestID)
        let info = try makeDisplayInfo(id: 1, width: 320, height: 180)
        try await receive(.surfaceChanged(SurfaceOutcome(
            requestID: id,
            surfaceRevision: 1,
            surface: .display(info),
            rejection: rejection
        )))
    }

    func lists() async -> [UUID] {
        await sentMessages().compactMap { if case let .listWindows(id) = $0 { id } else { nil } }
    }

    func focused() async -> [WindowIdentity] {
        await sentMessages().compactMap { if case let .focusWindow(_, identity) = $0 { identity } else { nil } }
    }

    func displayRequests() async -> [VirtualDisplayRequest?] {
        await shelf.last?.displayRequests ?? []
    }
}
