import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension QRScannerAdapter {
    struct DualWSSDialTarget {
        let route: TransportRoute
        let endpoint: DualWebSocketEndpoint
    }

    func resolveCloudflareDialTarget(
        _ route: TransportRoute,
        hostKey: NoisePublicKey,
        context: PairingExecutionContext
    ) async -> PairingDialResolution {
        if case let .needsPersonal(denial) = await context.access(route, toHost: hostKey) {
            return .blockedByTier(denial)
        }
        let auth: CloudflareTunnelAuth = switch route {
        case .cloudflareNamedTunnel:
            await context.cloudflareAuthProvider(route)
        case .cloudflareQuickTunnel, .localNetwork, .tailnet:
            .none
        }
        guard let endpoint = try? context.dualWSSEndpointResolver(route, auth) else {
            return .unresolvable(route)
        }
        return .readyDualWSS(DualWSSDialTarget(route: route, endpoint: endpoint))
    }

    func attemptDualWSSPair(
        target: DualWSSDialTarget,
        plan: PairingAttemptPlan,
        identityKey: NoisePrivateKey,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async -> DialTargetAttemptOutcome {
        if Task.isCancelled {
            return .definitiveFailure(.connectionClosed)
        }
        if case let .needsPersonal(denial) = await context.access(target.route, toHost: plan.hostPublicKey) {
            return .blockedByTier(denial)
        }
        let transport = context.transportFactory(identityKey)
        do {
            _ = try await withTaskCancellationHandler {
                try await transport.pair(
                    dualWSSEndpoint: target.endpoint,
                    hostPublicKey: plan.hostPublicKey,
                    preSharedKey: plan.preSharedKey,
                    clientName: context.clientName,
                    onProvisionalSAS: onProvisionalSAS
                )
            } onCancel: {
                Task { await transport.close() }
            }
            return .connected(transport, route: target.route)
        } catch let error as NetworkAdapterError {
            await transport.close()
            if Task.isCancelled || isDefinitiveHostRejection(error) {
                return .definitiveFailure(error)
            }
            return .retryableFailure(error)
        } catch {
            await transport.close()
            return .retryableFailure(.connectionFailed("\(error)"))
        }
    }

    func extractCloudflareAccessFailure(
        from error: NetworkAdapterError?,
        route: TransportRoute
    ) -> (hostname: String, reason: CloudflareAccessFailureReason)? {
        guard let error, case let .cloudflareNamedTunnel(hostname) = route else {
            return nil
        }
        switch error {
        case .cloudflareAccessUnauthorized:
            return (hostname, .signInRequired)
        case .cloudflareAccessForbidden:
            return (hostname, .policyDenied)
        default:
            return nil
        }
    }

    func dispatchPairingResolution(
        _ resolution: PairingDialResolution,
        plan: PairingAttemptPlan,
        identityKey: NoisePrivateKey,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async -> DialTargetAttemptOutcome {
        switch resolution {
        case let .blockedByTier(denial):
            .blockedByTier(denial)
        case let .unresolvable(effectiveRoute):
            .retryableFailure(.connectionFailed("Could not resolve route \(effectiveRoute.canonicalString)"))
        case let .ready(target):
            await attemptDialTarget(
                target,
                plan: plan,
                identityKey: identityKey,
                context: context,
                onProvisionalSAS: onProvisionalSAS
            )
        case let .readyDualWSS(target):
            await attemptDualWSSPair(
                target: target,
                plan: plan,
                identityKey: identityKey,
                context: context,
                onProvisionalSAS: onProvisionalSAS
            )
        }
    }

    func isDefinitiveHostRejection(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .manualVerificationDenied,
             .hostBusy,
             .peerPersistenceFailed,
             .quickTunnelApprovalDenied:
            true
        case .pairingNotActive,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .unauthorizedPeer,
             .unverifiedHandshakeRejection,
             .tailscalePeerDenied,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
             .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain,
             .powerActionCancelledByCaller,
             .noise,
             .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .tailscaleLocalAPIUnavailable,
             .protocolViolation:
            false
        }
    }
}
