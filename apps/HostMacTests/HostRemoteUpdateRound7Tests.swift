import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Remote Update Round 7 Hardening", .serialized)
struct HostRemoteUpdateRound7Tests {
    @Test(
        "Loopback archive server stop immediately cancels active stalled connections",
        .timeLimit(.minutes(1))
    )
    func loopbackServerStopCancelsActiveStalledConnectionImmediately() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-r7-s22-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let archiveURL = tempRoot.appendingPathComponent("update.zip")
        try Data("signed-archive-payload".utf8).write(to: archiveURL)
        let server = try #require(HostUpdateLoopbackArchiveServer.start(archiveFileURL: archiveURL))
        defer { server.stop() }
        let port = try #require(server.downloadURL.port)

        let clientFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(clientFD >= 0)
        defer { Darwin.close(clientFD) }
        var recvTimeout = timeval(tv_sec: 1, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &recvTimeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(clientFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(connected == 0)

        try await Task.sleep(for: .milliseconds(100))
        server.stop()

        let readResult: Int = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var byte: UInt8 = 0
                let count = Darwin.read(clientFD, &byte, 1)
                continuation.resume(returning: count)
            }
        }
        #expect(readResult == 0)
    }

    @Test(
        "Committed preparation failure queues terminal status before any new check can queue progress",
        .timeLimit(.minutes(1))
    )
    func committedPreparationFailureQueuesTerminalStatusBeforeNewCheckProgress() async throws {
        let driver = ScriptedRemoteUpdateDriver()
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: driver, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        _ = try await receiveUpdateStatus(on: client) { $0.state == .checking }
        try driver.emitAvailable(HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Notes"))
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
        try await waitUntilMain { driver.installedTargets == [target] }
        let committed = try await driver.onBeforeRelaunch?(#require(driver.lastAttemptID), target) ?? false
        #expect(committed == true)
        driver.isRemoteActive = false

        let sessionID = try #require(host.activeSessionID)
        let arbiter = try #require(host.sessionArbiter)
        let peer = host.makeRemoteUpdatePeer(sessionID: sessionID, on: arbiter)
        let arbiterEntered = DispatchSemaphore(value: 0)
        let arbiterRelease = DispatchSemaphore(value: 0)
        let holdArbiterTask = Task.detached {
            _ = await arbiter.tryPerformSleepForActiveSession(sessionID: sessionID) {
                arbiterEntered.signal()
                arbiterRelease.wait()
                return false
            }
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                arbiterEntered.wait()
                continuation.resume()
            }
        }
        let failureTask = Task { @MainActor in
            await driver.onCommittedPreparationFailed?(.networkError)
        }
        try await waitUntilMain { !host.remoteUpdate.isRelaunchCommitted }
        host.enqueueRemoteUpdateSend(.checking, peer: peer)
        arbiterRelease.signal()
        await holdArbiterTask.value
        await failureTask.value

        let first = try await receiveUpdateStatus(on: client) { _ in true }
        let second = try await receiveUpdateStatus(on: client) { _ in true }
        #expect(first.state == .failed(.networkError))
        #expect(second.state == .checking)
    }

    @Test(
        "Install handler captures attempt ID before authorization and never adopts or clears a replacement attempt",
        .timeLimit(.minutes(1))
    )
    func installHandlerCapturesAttemptIDBeforeAuthAndNeverAdoptsOrClearsReplacementAttempt() async throws {
        let driver = ScriptedRemoteUpdateDriver()
        let auditLog = InMemoryCareAuditLog()
        let authEntered = DispatchSemaphore(value: 0)
        let authRelease = DispatchSemaphore(value: 0)
        let checker = HookedAccessibilityChecker { true }
        let (host, client) = try await makeConnectedHost(
            driver: driver,
            auditLog: auditLog,
            accessibilityChecker: checker
        )
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        _ = try await receiveUpdateStatus(on: client) { $0.state == .checking }
        try driver.emitAvailable(HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Notes"))
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }

        let sessionID = try #require(host.activeSessionID)
        let arbiter = try #require(host.sessionArbiter)
        let checkCount = Mutex(0)
        checker.setHook {
            let count = checkCount.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 3 {
                authEntered.signal()
                authRelease.wait()
            }
            return true
        }
        let install1Task = Task { @MainActor in
            _ = await host.handleHostUpdateControlMessage(
                .installHostUpdate(expectedVersion: target.version, expectedBuild: target.build),
                sessionID: sessionID,
                on: arbiter
            )
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                authEntered.wait()
                continuation.resume()
            }
        }
        let attempt2ID = UUID()
        host.remoteUpdate.attemptID = attempt2ID
        authRelease.signal()
        await install1Task.value

        #expect(driver.installedTargets.isEmpty)
        #expect(host.remoteUpdate.attemptID == attempt2ID)
        #expect(host.remoteUpdate.hasInstallRequest == false)
    }
}

private final class HookedAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private let hook: Mutex<@Sendable () -> Bool>

    init(hook: @escaping @Sendable () -> Bool) {
        self.hook = Mutex(hook)
    }

    func setHook(_ next: @escaping @Sendable () -> Bool) {
        hook.withLock { $0 = next }
    }

    func isAccessibilityTrusted() -> Bool {
        let current = hook.withLock { $0 }
        return current()
    }
}

private extension HostRemoteUpdateRound7Tests {
    func makeConnectedHost(
        driver: any HostRemoteUpdateDriving,
        auditLog: any CareAuditLogging,
        accessibilityChecker: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true)
    ) async throws -> (HostSessionController, ClientQuicTransport) {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let host = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessibilityChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(auditLog: auditLog),
            remoteUpdateDriver: driver
        )
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }
        return (host, client)
    }

    func receiveUpdateStatus(
        on client: ClientQuicTransport,
        matching predicate: (HostUpdateStatusPayload) -> Bool
    ) async throws -> HostUpdateStatusPayload {
        for _ in 0 ..< 12 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .hostUpdateStatus(payload) = try ControlMessage.decode(frame.payload),
               predicate(payload) {
                return payload
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }
}
