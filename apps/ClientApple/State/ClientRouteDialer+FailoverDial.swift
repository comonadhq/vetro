import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension ClientRouteDialer {
    private enum SingleCandidateOutcome: Sendable {
        case connected(EstablishedFailoverSession)
        case revoked(String)
        case hostWideRejected(NetworkAdapterError)
        case cancelled
        case routeFailed(String)
    }

    private enum WelcomeExchangeOutcome: Sendable {
        case welcome(FailoverWelcomePayload)
        case revoked(String)
        case failed(String)
    }

    func dialSuffix(
        _ candidates: [RankedCandidate],
        context: FailoverCycleContext
    ) async -> FailoverCycleOutcome {
        var lastFailure: String?
        for candidate in candidates {
            guard await context.isValid(), !Task.isCancelled else {
                return .cancelled
            }
            if !candidate.route.isLocalNetwork {
                let allowed = await context.canUseRemote()
                if !allowed {
                    continue
                }
            }
            await context.onAttemptingRoute(candidate.route)
            switch await dialAndAwaitWelcome(candidate: candidate, context: context) {
            case let .connected(session):
                return .connected(session)
            case let .revoked(reason):
                return .revoked(reason)
            case let .hostWideRejected(error):
                return .hostWideRejected(error)
            case .cancelled:
                return .cancelled
            case let .routeFailed(detail):
                lastFailure = detail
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
            if OrderedRouteProbe.defaultHostWideTerminal(error) {
                return .hostWideRejected(error)
            }
            return .routeFailed("\(error)")
        }
        guard await isRouteAuthorizedAndValid(candidate.route, context: context) else {
            await transport.close()
            return .cancelled
        }
        switch await exchangeHelloAndWelcome(on: transport, context: context) {
        case let .welcome(payload):
            guard await isRouteAuthorizedAndValid(candidate.route, context: context) else {
                await transport.close()
                return .cancelled
            }
            return .connected(
                EstablishedFailoverSession(transport: transport, sas: sas, route: candidate.route, welcome: payload)
            )
        case let .revoked(reason):
            await transport.close()
            return .revoked(reason)
        case let .failed(detail):
            await transport.close()
            let stillValid = await context.isValid()
            return Task.isCancelled || !stillValid ? .cancelled : .routeFailed(detail)
        }
    }

    private func isRouteAuthorizedAndValid(_ route: TransportRoute, context: FailoverCycleContext) async -> Bool {
        guard !Task.isCancelled, await context.isValid() else {
            return false
        }
        if route.isLocalNetwork {
            return true
        }
        return await context.canUseRemote()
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
        case let .quic(target):
            return try await withCandidateDeadline(
                seconds: context.config.connectTimeoutSeconds,
                transport: transport
            ) { () async throws(NetworkAdapterError) -> String in
                try await openQuicTarget(target, on: transport, context: context)
            }
        case let .dualWSS(endpoint):
            guard await context.canUseRemote() else {
                throw .connectionClosed
            }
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

    private func openQuicTarget(
        _ target: ResolvedDialTarget,
        on transport: any ClientTransportSession,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> String {
        var lastError: NetworkAdapterError = .connectionFailed("No dial hosts")
        for dialHost in target.dialHosts {
            guard await isRouteAuthorizedAndValid(target.effectiveRoute, context: context) else {
                throw .connectionClosed
            }
            do throws(NetworkAdapterError) {
                return try await transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey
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
                    if case let .revoked(reason) = try? await readWelcomeReply(on: transport) {
                        return .revoked(reason)
                    }
                    throw error
                }
                return try await readWelcomeReply(on: transport)
            }
        } catch {
            return .failed("\(error)")
        }
    }

    private func encodeHelloFrame() throws(NetworkAdapterError) -> WireFrame {
        do {
            let payload = try ControlMessage.hello(
                protocolVersion: ControlMessage.currentProtocolVersion,
                deviceName: clientDeviceName,
                supportsHEVC: true
            ).encode()
            return try WireFrame(channel: .control, payload: payload)
        } catch {
            throw .connectionFailed("\(error)")
        }
    }

    private func readWelcomeReply(
        on transport: any ClientTransportSession
    ) async throws(NetworkAdapterError) -> WelcomeExchangeOutcome {
        while !Task.isCancelled {
            let frame = try await transport.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload)
            else {
                continue
            }
            switch message {
            case let .welcome(_, hostName, displays, inputEnabled):
                return .welcome(
                    FailoverWelcomePayload(hostName: hostName, displays: displays, inputEnabled: inputEnabled)
                )
            case let .revokeSession(reason):
                return .revoked(reason)
            case let .ping(timestampMs):
                if let pongBytes = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
                   let pongFrame = try? WireFrame(channel: .control, payload: pongBytes) {
                    try? await transport.sendFrame(pongFrame)
                }
            case .hello, .selectDisplay, .focusWindow, .requestKeyframe, .setInputEnabled, .pong, .clipboardText,
                 .configureVirtualDisplay, .displaysUpdated, .listWindows,
                 .windowList, .surfaceChanged, .requestSurfaceSync:
                break
            }
        }
        throw .connectionClosed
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
