import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

final class SharedDuration: Sendable {
    private let state = Mutex(Duration.zero)

    var value: Duration {
        state.withLock { $0 }
    }

    func set(_ value: Duration) {
        state.withLock { $0 = value }
    }
}

final class CountdownAccessibility: AccessibilityPermissionChecking {
    private let checksLeft = Mutex<Int?>(nil)

    func loseTrust(afterChecks count: Int) {
        checksLeft.withLock { $0 = count }
    }

    func isAccessibilityTrusted() -> Bool {
        checksLeft.withLock { left in
            guard let count = left else {
                return true
            }
            left = max(0, count - 1)
            return count > 0
        }
    }
}

struct ReceivedScan {
    let requestID: UUID
    let previewID: UUID
    let groups: [CleanupGroup]
}

@MainActor
struct CleanMacSession {
    let fixture: CleanMacFixture
    let controller: HostSessionController
    let client: ClientQuicTransport
    let log: InMemoryCareAuditLog

    static func start(
        fixture: CleanMacFixture? = nil,
        auditLog: (any CareAuditLogging)? = nil,
        requestAuditLog: (any CareAuditLogging)? = nil,
        accessibility: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true),
        openApps: (any OpenAppsPort)? = nil,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) async throws -> Self {
        let fixture = try fixture ?? CleanMacFixture()
        let memoryLog = InMemoryCareAuditLog()
        let controller = try fixture.controller(
            auditLog: auditLog ?? memoryLog,
            requestAuditLog: requestAuditLog,
            accessibility: accessibility,
            openApps: openApps,
            clock: clock
        )
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)
        return Self(fixture: fixture, controller: controller, client: client, log: memoryLog)
    }

    private init(
        fixture: CleanMacFixture,
        controller: HostSessionController,
        client: ClientQuicTransport,
        log: InMemoryCareAuditLog
    ) {
        self.fixture = fixture
        self.controller = controller
        self.client = client
        self.log = log
    }

    var peer: CareSessionPeer {
        get throws {
            try CareSessionPeer(
                sessionID: #require(controller.activeSessionID),
                host: #require(controller.sessionArbiter),
                deviceName: "Alex iPhone",
                peerKeyFingerprint: "sha256:sample"
            )
        }
    }

    func end() async {
        await client.close()
        await controller.stopHosting()
    }

    func send(_ message: CleanupMessage) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.cleanup(message).encode()))
    }

    func receive<Value>(_ pick: (ControlMessage) -> Value?) async throws -> Value {
        while true {
            let frame = try await client.receiveFrame()
            if frame.channel == .control, let value = try pick(ControlMessage.decode(frame.payload)) {
                return value
            }
        }
    }

    func next(for requestID: UUID) async throws -> CleanupMessage {
        try await receive { message in
            guard case let .cleanup(cleanup) = message else {
                return nil
            }
            return switch cleanup {
            case .scanEvent(requestID, _), .result(requestID, _), .refused(requestID, _): cleanup
            default: nil
            }
        }
    }

    func scan() async throws -> ReceivedScan {
        let requestID = UUID()
        try await send(.scan(requestID: requestID))
        return try await receiveScan(requestID: requestID)
    }

    func receiveScan(requestID: UUID) async throws -> ReceivedScan {
        var groups: [CleanupGroup] = []
        while true {
            switch try await next(for: requestID) {
            case let .scanEvent(_, .group(group)):
                groups.append(group)
            case let .scanEvent(_, .ready(previewID, _)):
                return ReceivedScan(requestID: requestID, previewID: previewID, groups: groups)
            case .scanEvent(_, .measuring):
                continue
            case let other:
                Issue.record("Expected a scan event, got \(other)")
                throw CancellationError()
            }
        }
    }

    private func selection(
        _ scan: ReceivedScan,
        _ paths: [CleanupGroupKind: [String]]
    ) throws -> CleanupSelection {
        try CleanupSelection(scan.groups.compactMap { group -> CleanupChoice? in
            guard let wanted = paths[group.kind], case let .found(findings) = group.content else {
                return nil
            }
            let indexes = findings.items.indices.filter { wanted.contains(findings.items[$0].path) }
            try #require(indexes.count == wanted.count)
            return try CleanupChoice(kind: group.kind, itemIndexes: indexes.map(UInt16.init))
        })
    }

    func clean(_ scan: ReceivedScan, _ paths: [CleanupGroupKind: [String]]) async throws -> CleanupResult {
        let requestID = UUID()
        try await send(.clean(requestID: requestID, previewID: scan.previewID, selection(scan, paths)))
        guard case let .result(_, result) = try await next(for: requestID) else {
            Issue.record("Expected a result")
            throw CancellationError()
        }
        return result
    }

    func progress(_ scan: ReceivedScan, _ paths: [CleanupGroupKind: [String]]) async throws -> [CleanupProgress] {
        let requestID = UUID()
        try await send(.clean(requestID: requestID, previewID: scan.previewID, selection(scan, paths)))
        var progress: [CleanupProgress] = []
        while true {
            let message = try await receive { message in
                if case let .cleanup(cleanup) = message { cleanup } else { nil }
            }
            switch message {
            case .progress(requestID, let step): progress.append(step)
            case .result(requestID, _): return progress
            default: continue
            }
        }
    }

    func refusal(of selection: CleanupSelection, previewID: UUID) async throws -> CareActionStatus {
        let requestID = UUID()
        try await send(.clean(requestID: requestID, previewID: previewID, selection))
        guard case let .refused(_, status) = try await next(for: requestID) else {
            Issue.record("Expected a refusal")
            throw CancellationError()
        }
        return status
    }

    func records(of action: String) -> [CareAuditEntry] {
        log.snapshot().filter { $0.action == action }
    }
}
