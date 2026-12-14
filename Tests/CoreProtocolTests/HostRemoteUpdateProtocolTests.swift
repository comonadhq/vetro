import Foundation
import Testing
@testable import CoreProtocol

@Suite("Host Remote Update Protocol v11 Bit 9 and Control Tags 41-44")
struct HostRemoteUpdateProtocolTests {
    @Test("ProtocolFeatureSet allocates bit 9 for hostRemoteUpdate inside v1Baseline [control:proto-host-update-bit9]")
    func protocolFeatureSetAllocatesBitNineInsideBaseline() {
        #expect(ProtocolFeatureSet.hostRemoteUpdate.rawValue == (UInt64(1) << 9))
        #expect(ProtocolFeatureSet.v1Baseline.contains(.hostRemoteUpdate))
        #expect((ProtocolFeatureSet.knownMask & ProtocolFeatureSet.hostRemoteUpdate.rawValue) != 0)

        let olderV11Peer = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        let negotiated = ProtocolFeatureSet.negotiateFeatures(.v1Baseline, olderV11Peer)
        #expect(!negotiated.contains(.hostRemoteUpdate))
        #expect(negotiated == olderV11Peer)
    }

    @Test("ControlMessage tags 41 to 44 round-trip across every state and reason [control:wire-host-update-tags]")
    func controlMessagesRoundTripAllStatesAndReasons() throws {
        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let next = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let available = try HostUpdateAvailableInfo(
            available: next,
            releaseNotesSummary: "Signed security and stability fixes."
        )

        var messages: [ControlMessage] = [
            .checkHostUpdate,
            .installHostUpdate(expectedVersion: next.version, expectedBuild: next.build),
            .cancelHostUpdate,
            .revokeSession(reason: .hostUpdating)
        ]

        let states: [HostUpdateState] = [
            .idle,
            .checking,
            .upToDate,
            .available(available),
            .downloading(progressPercent: 0),
            .downloading(progressPercent: 42),
            .downloading(progressPercent: 100),
            .extracting(progressPercent: 0),
            .extracting(progressPercent: 85),
            .extracting(progressPercent: 100),
            .readyToInstall(next),
            .installing(next),
            .relaunching(next)
        ] + HostUpdateFailureReason.allCases.flatMap { reason in
            [HostUpdateState.unavailable(reason), HostUpdateState.failed(reason)]
        }

        for state in states {
            try messages.append(.hostUpdateStatus(HostUpdateStatusPayload(current: current, state: state)))
        }

        for message in messages {
            let encoded = try message.encode()
            let decoded = try ControlMessage.decode(encoded)
            #expect(decoded == message)
        }

        #expect(try ControlMessage.checkHostUpdate.encode() == Data([41]))
        #expect(try ControlMessage.hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .idle))
            .encode().first == 42)
        #expect(try ControlMessage.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000")
            .encode().first == 43)
        #expect(try ControlMessage.cancelHostUpdate.encode() == Data([44]))
    }

    @Test("Host update wire bounds reject empty, oversized, out-of-range, and unknown values")
    func wireBoundsRejectMalformedPayloads() throws {
        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let maxVersion = String(repeating: "1", count: HostUpdateWireLimits.maxVersionBytes)
        let overVersion = String(repeating: "1", count: HostUpdateWireLimits.maxVersionBytes + 1)
        let maxBuild = String(repeating: "2", count: HostUpdateWireLimits.maxBuildBytes)
        let overBuild = String(repeating: "2", count: HostUpdateWireLimits.maxBuildBytes + 1)
        let maxNotes = String(repeating: "a", count: HostUpdateWireLimits.maxReleaseNotesBytes)
        let overNotes = String(repeating: "a", count: HostUpdateWireLimits.maxReleaseNotesBytes + 1)

        _ = try HostUpdateVersionInfo(version: maxVersion, build: maxBuild)
        _ = try HostUpdateAvailableInfo(available: current, releaseNotesSummary: maxNotes)

        #expect(throws: ProtocolError.self) { _ = try HostUpdateVersionInfo(version: "", build: "1") }
        #expect(throws: ProtocolError.self) { _ = try HostUpdateVersionInfo(version: "   ", build: "1") }
        #expect(throws: ProtocolError.self) { _ = try HostUpdateVersionInfo(version: overVersion, build: "1") }
        #expect(throws: ProtocolError.self) { _ = try HostUpdateVersionInfo(version: "1.0.0", build: "") }
        #expect(throws: ProtocolError.self) { _ = try HostUpdateVersionInfo(version: "1.0.0", build: overBuild) }
        #expect(throws: ProtocolError.self) {
            _ = try HostUpdateAvailableInfo(available: current, releaseNotesSummary: overNotes)
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostUpdateStatusPayload(current: current, state: .downloading(progressPercent: 101))
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostUpdateStatusPayload(current: current, state: .extracting(progressPercent: 101))
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.installHostUpdate(expectedVersion: "", expectedBuild: "1").encode()
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.installHostUpdate(expectedVersion: overVersion, expectedBuild: "1").encode()
        }

        var invalidStateBytes = Data([42, 0, 5])
        invalidStateBytes.append(Data("1.0.0".utf8))
        invalidStateBytes.append(contentsOf: [0, 1])
        invalidStateBytes.append(Data("1".utf8))
        invalidStateBytes.append(99)
        var invalidReasonBytes = Data([42, 0, 5])
        invalidReasonBytes.append(Data("1.0.0".utf8))
        invalidReasonBytes.append(contentsOf: [0, 1])
        invalidReasonBytes.append(Data("1".utf8))
        invalidReasonBytes.append(contentsOf: [10, 0])
        for malformed in [invalidStateBytes, invalidReasonBytes] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(malformed) }
        }
        #expect(throws: ProtocolError.trailingBytes(1)) { _ = try ControlMessage.decode(Data([41, 0])) }
        #expect(throws: ProtocolError.trailingBytes(1)) { _ = try ControlMessage.decode(Data([44, 0])) }
    }

    @Test(
        "SessionStateMachine gates tags 41 to 44 on direction, phase, and bit 9 [control:session-host-update-gate]"
    )
    func sessionStateMachineEnforcesDirectionPhaseAndFeatureBit() throws {
        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let checkFrame = try WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode())
        let installFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000").encode()
        )
        let cancelFrame = try WireFrame(channel: .control, payload: ControlMessage.cancelHostUpdate.encode())
        let statusMessage = try ControlMessage.hostUpdateStatus(
            HostUpdateStatusPayload(current: current, state: .checking)
        )
        let statusFrame = try WireFrame(channel: .control, payload: statusMessage.encode())
        try verifyHostDirectionAndBit9Gating(
            clientFrames: [checkFrame, installFrame, cancelFrame],
            statusFrame: statusFrame
        )
        try verifyClientDirectionAndBit9Gating(
            checkFrame: checkFrame,
            statusFrame: statusFrame,
            expectedStatus: statusMessage
        )
    }

    private func verifyHostDirectionAndBit9Gating(clientFrames: [WireFrame], statusFrame: WireFrame) throws {
        var hostLegacy = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try hostLegacy.completeHandshake(peerID: "iphone", inputEnabled: true)
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try hostLegacy.handleIncomingFrame(clientFrames[0])
        }
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try hostLegacy.handleIncomingFrame(statusFrame)
        }
        let legacyFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        let legacyHello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(deviceName: "Old iPhone", supportsHEVC: true, features: legacyFeatures)
            ).encode()
        )
        _ = try hostLegacy.handleIncomingFrame(legacyHello)
        for frame in clientFrames {
            #expect(throws: ProtocolError.invalidState(expected: "hostRemoteUpdate", actual: "featureNotNegotiated")) {
                _ = try hostLegacy.handleIncomingFrame(frame)
            }
        }
        var hostModern = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try hostModern.completeHandshake(peerID: "iphone", inputEnabled: true)
        let modernHello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(deviceName: "Modern iPhone", supportsHEVC: true, features: .v1Baseline)
            ).encode()
        )
        _ = try hostModern.handleIncomingFrame(modernHello)
        #expect(try hostModern.handleIncomingFrame(clientFrames[0]) == .acceptControl(.checkHostUpdate))
        #expect(
            try hostModern.handleIncomingFrame(clientFrames[1])
                == .acceptControl(.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000"))
        )
        #expect(try hostModern.handleIncomingFrame(clientFrames[2]) == .acceptControl(.cancelHostUpdate))
    }

    private func verifyClientDirectionAndBit9Gating(
        checkFrame: WireFrame,
        statusFrame: WireFrame,
        expectedStatus: ControlMessage
    ) throws {
        let legacyFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        let hostUpdatingRevoke = try WireFrame(
            channel: .control,
            payload: ControlMessage.revokeSession(reason: .hostUpdating).encode()
        )
        var clientLegacy = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: .v1Baseline)
        try clientLegacy.completeHandshake(peerID: "mac", inputEnabled: true)
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try clientLegacy.handleIncomingFrame(statusFrame)
        }
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try clientLegacy.handleIncomingFrame(hostUpdatingRevoke)
        }
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try clientLegacy.handleIncomingFrame(checkFrame)
        }
        let legacyWelcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Old Mac", displays: [], inputEnabled: true, features: legacyFeatures)
            ).encode()
        )
        _ = try clientLegacy.handleIncomingFrame(legacyWelcome)
        #expect(throws: ProtocolError.invalidState(expected: "hostRemoteUpdate", actual: "featureNotNegotiated")) {
            _ = try clientLegacy.handleIncomingFrame(statusFrame)
        }
        #expect(throws: ProtocolError.invalidState(expected: "hostRemoteUpdate", actual: "featureNotNegotiated")) {
            _ = try clientLegacy.handleIncomingFrame(hostUpdatingRevoke)
        }
        var clientModern = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: .v1Baseline)
        try clientModern.completeHandshake(peerID: "mac", inputEnabled: true)
        let modernWelcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Modern Mac", displays: [], inputEnabled: true, features: .v1Baseline)
            ).encode()
        )
        _ = try clientModern.handleIncomingFrame(modernWelcome)
        #expect(try clientModern.handleIncomingFrame(statusFrame) == .acceptControl(expectedStatus))
        #expect(try clientModern.handleIncomingFrame(hostUpdatingRevoke) == .terminate(reason: .hostUpdating))
    }

    @Test("RevokeSessionReason.hostUpdating falls back to hostStopped without negotiated bit 9")
    func revokeReasonHostUpdatingFallsBackForOlderProtocol11Peers() {
        let olderV11 = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        #expect(RevokeSessionReason.hostUpdating.wireReason(for: .v1Baseline) == .hostUpdating)
        #expect(RevokeSessionReason.hostUpdating.wireReason(for: olderV11) == .hostStopped)
        #expect(RevokeSessionReason.hostUpdating.wireReason(for: nil) == .hostStopped)
        #expect(RevokeSessionReason.hostSleeping.wireReason(for: olderV11) == .hostSleeping)
        #expect(RevokeSessionReason.peerRevoked.wireReason(for: nil) == .peerRevoked)
    }
}
