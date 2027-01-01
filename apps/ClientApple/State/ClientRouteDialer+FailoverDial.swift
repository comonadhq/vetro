import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension ClientRouteDialer {
    static let maxFramesBeforeWelcome = 8

    private enum SingleCandidateOutcome: Sendable {
        case connected(EstablishedFailoverSession)
        case revoked(RevokeSessionReason)
        case hostWideRejected(NetworkAdapterError)
        case incompatibleProtocolVersion(UInt16)
        case cancelled
        case routeFailed(NetworkAdapterError)
    }

    private enum WelcomeExchangeOutcome: Sendable {
        case welcome(FailoverWelcomePayload, framesBeforeWelcome: [WireFrame])
        case revoked(RevokeSessionReason)
        case incompatibleProtocolVersion(UInt16)
        case failed(NetworkAdapterError)
    }

    func dialInOrder(
        _ candidates: [RankedCandidate],
        context: FailoverCycleContext
    ) async -> FailoverCycleOutcome {
        var lastFailure: NetworkAdapterError?
        for candidate in candidates {
            guard await context.isValid(), !Task.isCancelled else {
                return .cancelled
            }
            await context.onAttemptingRoute(candidate.route)
            switch await dialAndAwaitWelcome(candidate: candidate, context: context) {
            case let .connected(session):
                return .connected(session)
            case let .revoked(reason):
                return .revoked(reason)
            case let .hostWideRejected(error):
                return .hostWideRejected(error)
            case let .incompatibleProtocolVersion(version):
                return .incompatibleProtocolVersion(version)
            case .cancelled:
                return .cancelled
            case let .routeFailed(error):
                lastFailure = error
            }
        }
        return .failed(lastFailure)
    }

    private func dialAndAwaitWelcome(
        candidate: RankedCandidate,
        context: FailoverCycleContext
    ) async -> SingleCandidateOutcome {
        let transport = transportFactory(context.identityKey)
        let sas: String
        do throws(NetworkAdapterError) {
            sas = try await openCandidateTransport(candidate, on: transport, context: context)
        } catch {
            await transport.close()
            let stillValid = await context.isValid()
            if Task.isCancelled || !stillValid {
                return .cancelled
            }
            if case let .protocolViolation(.unsupportedProtocolVersion(version)) = error {
                return .incompatibleProtocolVersion(version)
            }
            if OrderedRouteProbe.defaultHostWideTerminal(error) {
                return .hostWideRejected(error)
            }
            return .routeFailed(error.heard(over: candidate.route))
        }
        guard await context.isValid(), !Task.isCancelled else {
            await transport.close()
            return .cancelled
        }
        switch await exchangeHelloAndWelcome(on: transport, context: context) {
        case let .welcome(payload, framesBeforeWelcome):
            guard await context.isValid(), !Task.isCancelled else {
                await transport.close()
                return .cancelled
            }
            return .connected(
                EstablishedFailoverSession(
                    transport: transport,
                    sas: sas,
                    route: candidate.route,
                    welcome: payload,
                    framesBeforeWelcome: framesBeforeWelcome
                )
            )
        case let .revoked(reason):
            await transport.close()
            return .revoked(reason)
        case let .incompatibleProtocolVersion(version):
            await transport.close()
            return .incompatibleProtocolVersion(version)
        case let .failed(error):
            await transport.close()
            let stillValid = await context.isValid()
            return Task.isCancelled || !stillValid ? .cancelled : .routeFailed(error)
        }
    }

    private func openCandidateTransport(
        _ candidate: RankedCandidate,
        on transport: any ClientTransportSession,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> String {
        switch candidate.target {
        case let .bonjour(discovered):
            return try await withCandidateDeadline(
                seconds: context.config.connectTimeoutSeconds,
                transport: transport
            ) { () async throws(NetworkAdapterError) -> String in
                try await transport.connect(endpoint: discovered.endpoint, hostPublicKey: context.hostKey)
            }
        case let .quic(probedTarget):
            return try await withCandidateDeadline(
                seconds: context.config.connectTimeoutSeconds,
                transport: transport
            ) { () async throws(NetworkAdapterError) -> String in
                let target = try await dialTargetForNewSender(candidate.route, probedTarget: probedTarget)
                return try await openQuicTarget(target, on: transport, context: context)
            }
        case let .dualWSS(endpoint):
            do {
                return try await withTaskCancellationHandler {
                    try await transport.connect(
                        dualWSSEndpoint: endpoint,
                        hostPublicKey: context.hostKey,
                        timeoutSeconds: context.config.connectTimeoutSeconds
                    )
                } onCancel: {
                    Task { await transport.close() }
                }
            } catch let error as NetworkAdapterError {
                throw error
            } catch {
                throw .connectionClosed
            }
        }
    }

    private func dialTargetForNewSender(
        _ route: TransportRoute,
        probedTarget: ResolvedDialTarget
    ) async throws(NetworkAdapterError) -> ResolvedDialTarget {
        switch route {
        case .tailnet:
            guard let target = await resolveDialTarget(route) else {
                throw .connectionFailed("No tailnet packet path to \(route.canonicalString)")
            }
            return target
        case .localNetwork, .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return probedTarget
        }
    }

    private func openQuicTarget(
        _ target: ResolvedDialTarget,
        on transport: any ClientTransportSession,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> String {
        let deadline = deadlineFromNow(seconds: context.config.connectTimeoutSeconds)
        var lastError: NetworkAdapterError = .connectionFailed("No dial hosts")
        for (index, dialHost) in target.dialHosts.enumerated() {
            guard await context.isValid(), !Task.isCancelled else {
                throw .connectionClosed
            }
            let remaining = try remainingSeconds(until: deadline) / Double(target.dialHosts.count - index)
            do throws(NetworkAdapterError) {
                return try await transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey,
                    timeoutSeconds: remaining
                )
            } catch {
                lastError = error
                if OrderedRouteProbe.defaultHostWideTerminal(error) || !error.isAddressReachabilityFailure {
                    throw error
                }
            }
        }
        throw lastError
    }

    private func exchangeHelloAndWelcome(
        on transport: any ClientTransportSession,
        context: FailoverCycleContext
    ) async -> WelcomeExchangeOutcome {
        do throws(NetworkAdapterError) {
            return try await withCandidateDeadline(
                seconds: context.config.welcomeTimeoutSeconds,
                transport: transport
            ) { () async throws(NetworkAdapterError) -> WelcomeExchangeOutcome in
                let helloFrame = try encodeHelloFrame()
                do throws(NetworkAdapterError) {
                    try await transport.sendFrame(helloFrame)
                } catch {
                    if let fallback = try? await readWelcomeReply(on: transport) {
                        switch fallback {
                        case .revoked, .incompatibleProtocolVersion:
                            return fallback
                        case .welcome, .failed:
                            break
                        }
                    }
                    throw error
                }
                return try await readWelcomeReply(on: transport)
            }
        } catch {
            return .failed(error)
        }
    }

    private func encodeHelloFrame() throws(NetworkAdapterError) -> WireFrame {
        do {
            let payload = try ControlMessage.hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: clientDeviceName,
                    supportsHEVC: true,
                    features: localProtocolFeatures
                )
            ).encode()
            return try WireFrame(channel: .control, payload: payload)
        } catch {
            throw .connectionFailed("\(error)")
        }
    }

    private func readWelcomeReply(
        on transport: any ClientTransportSession
    ) async throws(NetworkAdapterError) -> WelcomeExchangeOutcome {
        var framesBeforeWelcome: [WireFrame] = []
        while !Task.isCancelled {
            let frame = try await transport.receiveFrame()
            guard frame.channel == .control else {
                if framesBeforeWelcome.count < Self.maxFramesBeforeWelcome {
                    framesBeforeWelcome.append(frame)
                }
                continue
            }
            let message: ControlMessage
            do {
                message = try ControlMessage.decode(frame.payload)
            } catch {
                if case let .unsupportedProtocolVersion(version) = error {
                    return .incompatibleProtocolVersion(version)
                }
                return .failed(.protocolViolation(error))
            }
            switch message {
            case let .welcome(welcome):
                guard welcome.protocolVersion == ControlMessage.currentProtocolVersion else {
                    return .incompatibleProtocolVersion(welcome.protocolVersion)
                }
                return .welcome(
                    FailoverWelcomePayload(
                        hostName: welcome.hostName,
                        displays: welcome.displays,
                        inputEnabled: welcome.inputEnabled,
                        features: welcome.features
                    ),
                    framesBeforeWelcome: framesBeforeWelcome
                )
            case let .revokeSession(reason):
                if reason == .hostUpdating {
                    return .failed(.connectionClosed)
                }
                return .revoked(reason)
            case let .ping(timestampMs):
                await answerPing(timestampMs, on: transport)
            case .hello, .selectDisplay, .focusWindow, .requestKeyframe, .setInputEnabled, .pong, .clipboardFromHost,
                 .configureVirtualDisplay, .displaysUpdated, .listWindows,
                 .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
                 .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
                 .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
                 .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
                 .listCareApps, .careAppList, .requestCarePreview, .carePreview,
                 .confirmCarePreview, .cancelCarePreview, .careActionResult,
                 .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
                 .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
                 .submitUnlockApproval, .unlockResult, .passwordFill, .biometricReconfirm, .inputBlock,
                 .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
                 .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps,
                 .hostStatus, .windows, .clipboard, .blackScreens, .touch,
                 .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign,
                 .jobAnswerResult, .askRequest, .askState, .askReadiness, .macPrompt, .leaveField, .device:
                break
            }
        }
        throw .connectionClosed
    }

    private func answerPing(_ timestampMs: UInt64, on transport: any ClientTransportSession) async {
        if let pongBytes = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
           let pongFrame = try? WireFrame(channel: .control, payload: pongBytes) {
            try? await transport.sendFrame(pongFrame)
        }
    }

    private func withCandidateDeadline<T: Sendable>(
        seconds: TimeInterval,
        transport: any ClientTransportSession,
        operation: @escaping @Sendable () async throws(NetworkAdapterError) -> T
    ) async throws(NetworkAdapterError) -> T {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(
            abort: { Task { await transport.close() } },
            waitForClosure: { await transport.close() }
        )
        return try await withSocketDeadline(
            deadlineFromNow(seconds: seconds),
            lifetime: lifetime,
            operation: { try await operation() }
        )
    }
}
