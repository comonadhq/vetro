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
        let port = try UInt16(#require(server.downloadURL.port))
        let clientFD = try connectLoopbackClient(to: port)
        defer { Darwin.close(clientFD) }
        var recvTimeout = timeval(tv_sec: 1, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &recvTimeout, socklen_t(MemoryLayout<timeval>.size))

        try await Task.sleep(for: .milliseconds(30))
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
        try await stageAndCommitRemoteUpdate(target: target, driver: driver, client: client)

        let sessionID = try #require(host.activeSessionID)
        let arbiter = try #require(host.sessionArbiter)
        let peer = host.makeRemoteUpdatePeer(sessionID: sessionID, on: arbiter)
        let arbiterEntered = DispatchSemaphore(value: 0)
        let arbiterRelease = DispatchSemaphore(value: 0)
        let holdArbiterTask = Task.detached {
            _ = await arbiter.tryPerformPowerCallForActiveSession(sessionID: sessionID) {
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

    @Test(
        "Committed preparation failure resumes new Session admission immediately even when send queue is stalled",
        .timeLimit(.minutes(1))
    )
    func committedPreparationFailureResumesNewSessionAdmissionWhileSendQueueIsStalled() async throws {
        let driver = ScriptedRemoteUpdateDriver()
        let auditLog = InMemoryCareAuditLog()
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let secondClientKey = NoisePrivateKey()
        let (host, client) = try await makeConnectedHost(
            driver: driver,
            auditLog: auditLog,
            hostKey: hostKey,
            clientKey: clientKey,
            extraPeers: [
                PairedPeer(
                    id: "ipad",
                    name: "Alex iPad",
                    publicKey: secondClientKey.publicKey,
                    pairedAtUnixSeconds: 1001
                )
            ]
        )
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await stageAndCommitRemoteUpdate(target: target, driver: driver, client: client)

        var releaseStalledSend: CheckedContinuation<Void, Never>?
        var stalledEntered = false
        host.enqueueRemoteUpdateAuditAndSend {
            stalledEntered = true
            await withCheckedContinuation { continuation in
                releaseStalledSend = continuation
            }
        }
        defer { releaseStalledSend?.resume() }
        try await waitUntilMain { stalledEntered }

        await client.close()
        try await waitUntilMain { host.activeSessionID == nil }

        let arbiter = try #require(host.sessionArbiter)
        let failureTask = Task { @MainActor in
            await driver.onCommittedPreparationFailed?(.networkError)
        }
        try await waitUntilMain { !host.remoteUpdate.isRelaunchCommitted }
        try await waitUntilMain { await arbiter.isAcceptingNewSessions }

        let port = try #require(host.listeningPort)
        let secondClient = ClientQuicTransport(clientStaticKey: secondClientKey)
        defer { Task { await secondClient.close() } }
        _ = try await secondClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let accepted = try await sendHelloAndAwaitWelcome(on: secondClient, deviceName: "Alex iPad", supportsHEVC: true)
        #expect(accepted == true)

        releaseStalledSend?.resume()
        releaseStalledSend = nil
        await failureTask.value
        #expect(auditLog.snapshot().contains { $0.action == "host_update_relaunch" && $0.result == "network_error" })
    }

    @Test(
        "Loopback server release before queued client handler runs still closes the accepted socket",
        .timeLimit(.minutes(1))
    )
    func loopbackServerReleaseBeforeQueuedClientHandlerRunsClosesSocket() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-r8-s24-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let archiveURL = tempRoot.appendingPathComponent("update.zip")
        try Data("signed-archive-payload".utf8).write(to: archiveURL)

        let testClientQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.s24", attributes: .concurrent)
        testClientQueue.suspend()
        var queueResumed = false
        defer {
            if !queueResumed {
                testClientQueue.resume()
            }
        }

        let handlerQueued = Mutex(false)
        var server: HostUpdateLoopbackArchiveServer? = HostUpdateLoopbackArchiveServer.start(
            archiveFileURL: archiveURL,
            clientQueue: testClientQueue,
            onClientQueued: { handlerQueued.withLock { $0 = true } }
        )
        try #require(server != nil)
        weak let weakServer = server
        let serverPort = try UInt16(#require(server?.downloadURL.port))

        let clientFD = try connectLoopbackClient(to: serverPort)
        defer { Darwin.close(clientFD) }
        let clientLocalPort = try #require(localPort(of: clientFD))

        try await waitUntilMain { handlerQueued.withLock { $0 } }
        #expect(openServerSocketFD(localPort: serverPort, peerPort: clientLocalPort) != nil)
        server?.stop()
        server = nil
        try await waitUntilMain { weakServer == nil }

        testClientQueue.resume()
        queueResumed = true
        await withCheckedContinuation { continuation in
            testClientQueue.async(flags: .barrier) {
                continuation.resume()
            }
        }
        try await waitUntilMain { !hasAnySocketBound(to: serverPort) }
    }

    @Test(
        "Owned loopback socket never invokes shutdown after close sequentially or concurrently",
        .timeLimit(.minutes(1))
    )
    func loopbackOwnedSocketNeverInvokesShutdownAfterClose() async throws {
        let closedCase = try makeRecordedOwnedSocketPair()
        defer { Darwin.close(closedCase.peerFD) }
        closedCase.owned.close()
        closedCase.owned.shutdown()
        closedCase.owned.close()
        #expect(closedCase.recordedOps() == ["close"])

        let liveCase = try makeRecordedOwnedSocketPair()
        defer { Darwin.close(liveCase.peerFD) }
        liveCase.owned.shutdown()
        var peerByte: UInt8 = 0
        #expect(Darwin.recv(liveCase.peerFD, &peerByte, 1, MSG_DONTWAIT) == 0)
        liveCase.owned.close()
        #expect(liveCase.recordedOps() == ["shutdown", "close"])

        for _ in 0 ..< 32 {
            let raceCase = try makeRecordedOwnedSocketPair()
            defer { Darwin.close(raceCase.peerFD) }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { raceCase.owned.close() }
                group.addTask { raceCase.owned.shutdown() }
            }
            let recorded = raceCase.recordedOps()
            #expect(recorded == ["close"] || recorded == ["shutdown", "close"])
        }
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
        accessibilityChecker: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true),
        hostKey: NoisePrivateKey = NoisePrivateKey(),
        clientKey: NoisePrivateKey = NoisePrivateKey(),
        extraPeers: [PairedPeer] = []
    ) async throws -> (HostSessionController, ClientQuicTransport) {
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ] + extraPeers)
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let host = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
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

    func stageAndCommitRemoteUpdate(
        target: HostUpdateVersionInfo,
        driver: ScriptedRemoteUpdateDriver,
        client: ClientQuicTransport
    ) async throws {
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

    func connectLoopbackClient(to port: UInt16) throws -> Int32 {
        let clientFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(clientFD >= 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(clientFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            Darwin.close(clientFD)
        }
        try #require(connected == 0)
        return clientFD
    }

    func socketPort(
        of fd: Int32,
        using lookup: (Int32, UnsafeMutablePointer<sockaddr>?, UnsafeMutablePointer<socklen_t>?) -> Int32
    ) -> UInt16? {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { lookup(fd, $0, &len) }
        }
        guard result == 0, addr.sin_family == sa_family_t(AF_INET) else { return nil }
        return UInt16(bigEndian: addr.sin_port)
    }

    func localPort(of fd: Int32) -> UInt16? { socketPort(of: fd, using: Darwin.getsockname) }

    func openServerSocketFD(localPort targetLocal: UInt16, peerPort targetPeer: UInt16) -> Int32? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd") else {
            return nil
        }
        for name in entries {
            guard let fd = Int32(name),
                  localPort(of: fd) == targetLocal,
                  socketPort(of: fd, using: Darwin.getpeername) == targetPeer
            else {
                continue
            }
            return fd
        }
        return nil
    }

    func hasAnySocketBound(to targetLocal: UInt16) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd") else {
            return false
        }
        return entries.contains { name in
            guard let fd = Int32(name) else { return false }
            return localPort(of: fd) == targetLocal
        }
    }

    func makeRecordedOwnedSocketPair() throws -> RecordedOwnedSocketPair {
        var pair: [Int32] = [-1, -1]
        try #require(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        return RecordedOwnedSocketPair(ownedFD: pair[0], peerFD: pair[1])
    }
}

private struct RecordedOwnedSocketPair: Sendable {
    final class Log: @unchecked Sendable {
        let ops = Mutex<[String]>([])
    }

    let owned: LoopbackOwnedSocket
    let peerFD: Int32
    private let log = Log()

    init(ownedFD: Int32, peerFD: Int32) {
        let log = log
        self.peerFD = peerFD
        owned = LoopbackOwnedSocket(
            ownedFD,
            shutdownFD: { fd in
                log.ops.withLock { $0.append("shutdown") }
                _ = Darwin.shutdown(fd, SHUT_RDWR)
            },
            closeFD: { fd in
                log.ops.withLock { $0.append("close") }
                _ = Darwin.close(fd)
            }
        )
    }

    func recordedOps() -> [String] { log.ops.withLock { $0 } }
}
