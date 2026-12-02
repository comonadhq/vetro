import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct QRScannerAdapter: Sendable {
    typealias TransportFactory = @Sendable (NoisePrivateKey) -> any ClientTransportSession

    static func parseQRURI(_ uri: String, nowUnixSeconds: Int64) throws(ClientPairingError) -> PairingPayload {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try PairingPayload.decodeURI(trimmed, nowUnixSeconds: nowUnixSeconds)
        } catch NoiseError.pairingExpired {
            throw .expiredPayload
        } catch {
            throw .invalidQRCode("\(error)")
        }
    }

    static func parseManualInput(_ input: ManualPairingInput) throws(ClientPairingError) -> ParsedManualPairing {
        let rawHost = input.hostAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawHost.isEmpty else {
            throw .invalidManualInput("Host address is required.")
        }
        let route: TransportRoute
        let normalizedHost: String
        let port: UInt16
        if rawHost.contains("://") {
            let parsedRoute: TransportRoute
            do {
                parsedRoute = try parseTransportRoute(rawHost)
            } catch {
                throw .invalidManualInput("Host address is invalid.")
            }
            switch parsedRoute {
            case let .localNetwork(host, routePort), let .tailscaleDirect(host, routePort):
                route = parsedRoute
                normalizedHost = host
                port = routePort
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                throw .invalidManualInput("Cloudflare Tunnel routes are not enabled in this release yet.")
            }
        } else {
            let strippedHost = stripIPv6Brackets(rawHost)
            guard !strippedHost.isEmpty, !strippedHost.contains(",") else {
                throw .invalidManualInput("Host address is invalid.")
            }
            let trimmedPort = input.portString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedPort = UInt16(trimmedPort), parsedPort > 0 else {
                throw .invalidManualInput("Port must be between 1 and 65535.")
            }
            normalizedHost = strippedHost
            port = parsedPort
            route = TailscaleAddressClassifier.classifyRoute(
                .localNetwork(host: strippedHost, port: parsedPort),
                resolvedIPs: []
            )
        }

        let trimmedName = input.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? normalizedHost : trimmedName
        guard resolvedName.count <= PairingPayload.maxHostNameLength else {
            throw .invalidManualInput("Host name must be at most \(PairingPayload.maxHostNameLength) characters.")
        }

        let hostKey = try decodePublicKey(input.hostPublicKeyBase64URL)
        let psk = try decodePreSharedKey(input.preSharedKeyBase64URL)

        return ParsedManualPairing(
            host: normalizedHost,
            port: port,
            route: route,
            hostPublicKey: hostKey,
            preSharedKey: psk,
            hostName: resolvedName
        )
    }

    static func parseTransportRoute(_ raw: String) throws(ClientPairingError) -> TransportRoute {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("://") {
            if let route = try? TransportRoute.parse(trimmed) {
                return TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
            }
            throw .invalidQRCode("invalid route endpoint")
        }
        let parsed = try parseHostPortEndpoint(trimmed)
        let candidate = TransportRoute.localNetwork(host: parsed.host, port: parsed.port)
        return TailscaleAddressClassifier.classifyRoute(candidate, resolvedIPs: [])
    }

    static func parseEndpoint(_ raw: String) throws(ClientPairingError) -> (host: String, port: UInt16) {
        let route = try parseTransportRoute(raw)
        switch route {
        case let .localNetwork(host, port), let .tailscaleDirect(host, port):
            return (host, port)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            throw .invalidQRCode("Cloudflare Tunnel routes are not enabled in this release yet")
        }
    }

    func pairHost(
        request: PairingRequest,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver? = nil
    ) async throws(ClientPairingError) -> PairedHostRecord {
        let initialRemoteAllowed = await context.canUseRemoteRoutes()
        let plan = try makePairingAttemptPlan(from: request, allowRemoteRoutes: initialRemoteAllowed)
        let identity = try loadIdentity(from: context.identityStore)

        let handshakeOutcome = try await executePairingHandshake(
            plan: plan,
            identity: identity,
            context: context,
            onProvisionalSAS: onProvisionalSAS
        )
        let transport = handshakeOutcome.transport

        let existingGroupID = await (try? context.hostStore.loadHosts())?
            .first(where: { $0.publicKeyHex == plan.hostPublicKey.hexString })?
            .groupID
        let record = PairedHostRecord(
            hostName: plan.hostName,
            publicKeyHex: plan.hostPublicKey.hexString,
            endpoints: handshakeOutcome.persistedEndpoints,
            pairedAtUnixSeconds: context.nowUnixSeconds,
            lastConnectedAtUnixSeconds: context.nowUnixSeconds,
            groupID: existingGroupID
        )

        do {
            try await context.hostStore.saveHost(record)
        } catch {
            await transport.close()
            if identity.didCreateNewKey {
                try? context.identityStore.deleteStaticKey()
            }
            throw .persistenceFailed(describeKeychainError(error))
        }

        await transport.close()
        return record
    }
}

private extension QRScannerAdapter {
    struct PairingAttemptPlan {
        let dialRoutes: [TransportRoute]
        let preservedEndpoints: [String]
        let hostPublicKey: NoisePublicKey
        let preSharedKey: NoisePreSharedKey
        let hostName: String
    }

    static func parseHostPortEndpoint(_ trimmed: String) throws(ClientPairingError) -> (host: String, port: UInt16) {
        if trimmed.hasPrefix("[") {
            return try parseBracketedIPv6Endpoint(trimmed)
        }
        guard let colonIndex = trimmed.lastIndex(of: ":") else {
            throw .invalidQRCode("endpoint missing port")
        }
        let host = String(trimmed[..<colonIndex])
        let portString = String(trimmed[trimmed.index(after: colonIndex)...])
        guard !host.isEmpty, let port = UInt16(portString), port > 0 else {
            throw .invalidQRCode("invalid endpoint host or port")
        }
        return (host, port)
    }

    static func parseBracketedIPv6Endpoint(
        _ trimmed: String
    ) throws(ClientPairingError) -> (host: String, port: UInt16) {
        guard let closeIndex = trimmed.firstIndex(of: "]") else {
            throw .invalidQRCode("unclosed IPv6 endpoint")
        }
        let host = String(trimmed[trimmed.index(after: trimmed.startIndex) ..< closeIndex])
        let afterBracket = trimmed.index(after: closeIndex)
        guard afterBracket < trimmed.endIndex, trimmed[afterBracket] == ":" else {
            throw .invalidQRCode("missing port in IPv6 endpoint")
        }
        let portString = String(trimmed[trimmed.index(after: afterBracket)...])
        guard !host.isEmpty, let port = UInt16(portString), port > 0 else {
            throw .invalidQRCode("invalid IPv6 endpoint port")
        }
        return (host, port)
    }

    func makePairingAttemptPlan(
        from request: PairingRequest,
        allowRemoteRoutes: Bool
    ) throws(ClientPairingError) -> PairingAttemptPlan {
        switch request {
        case let .qr(payload):
            guard !payload.endpoints.isEmpty else {
                throw .invalidQRCode("no endpoints in payload")
            }
            var parsedRoutes: [TransportRoute] = []
            var canonicalPreserved: [String] = []
            for raw in payload.endpoints {
                let route = try Self.parseTransportRoute(raw)
                canonicalPreserved.append(route.canonicalString)
                if !parsedRoutes.contains(route) {
                    parsedRoutes.append(route)
                }
            }
            let ordered = parsedRoutes.sorted { $0.priorityRank < $1.priorityRank }
            let dialable = ordered.filter { route in
                route.isLocalNetwork || (route.quicHostPort != nil && allowRemoteRoutes)
            }
            if dialable.isEmpty {
                if !allowRemoteRoutes, ordered.contains(where: { !$0.isLocalNetwork }) {
                    throw .remoteTransportRequiresPersonal
                }
                throw .invalidQRCode("no supported routes in payload")
            }
            return PairingAttemptPlan(
                dialRoutes: dialable,
                preservedEndpoints: canonicalPreserved,
                hostPublicKey: payload.hostPublicKey,
                preSharedKey: payload.preSharedKey,
                hostName: payload.hostName
            )
        case let .manual(parsed):
            if !parsed.route.isLocalNetwork, !allowRemoteRoutes {
                throw .remoteTransportRequiresPersonal
            }
            return PairingAttemptPlan(
                dialRoutes: [parsed.route],
                preservedEndpoints: [parsed.formattedEndpoint],
                hostPublicKey: parsed.hostPublicKey,
                preSharedKey: parsed.preSharedKey,
                hostName: parsed.hostName
            )
        }
    }

    func loadIdentity(from store: ClientIdentityStore) throws(ClientPairingError) -> ClientIdentityLoadResult {
        do {
            return try store.loadOrCreateStaticKey()
        } catch {
            throw .persistenceFailed(describeKeychainError(error))
        }
    }

    enum PairingDialResolution {
        case ready(ResolvedDialTarget)
        case blockedByTier(TransportRoute)
        case unresolvable(TransportRoute)

        var effectiveRoute: TransportRoute {
            switch self {
            case let .ready(target): target.effectiveRoute
            case let .blockedByTier(route), let .unresolvable(route): route
            }
        }
    }

    enum DialTargetAttemptOutcome {
        case connected(any ClientTransportSession)
        case blockedByTier
        case definitiveFailure(NetworkAdapterError)
        case retryableFailure(NetworkAdapterError?)
    }

    func executePairingHandshake(
        plan: PairingAttemptPlan,
        identity: ClientIdentityLoadResult,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(ClientPairingError) -> (transport: any ClientTransportSession, persistedEndpoints: [String]) {
        var lastError: NetworkAdapterError?
        var blockedRemoteByTier = false
        var reclassifiedByCanonical: [String: String] = [:]
        for route in plan.dialRoutes {
            if Task.isCancelled {
                rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                throw .transportFailed("Pairing cancelled.")
            }
            let resolution = await resolveDialTarget(route, context: context)
            if resolution.effectiveRoute != route {
                reclassifiedByCanonical[route.canonicalString] = resolution.effectiveRoute.canonicalString
            }
            switch resolution {
            case .blockedByTier:
                blockedRemoteByTier = true
            case let .unresolvable(effectiveRoute):
                lastError = .connectionFailed("Could not resolve route \(effectiveRoute.canonicalString)")
            case let .ready(target):
                let outcome = await attemptDialTarget(
                    target,
                    plan: plan,
                    identityKey: identity.key,
                    context: context,
                    onProvisionalSAS: onProvisionalSAS
                )
                switch outcome {
                case let .connected(transport):
                    let updatedEndpoints = applyReclassifiedEndpoints(
                        plan.preservedEndpoints,
                        replacements: reclassifiedByCanonical
                    )
                    return (transport, updatedEndpoints)
                case .blockedByTier:
                    blockedRemoteByTier = true
                case let .definitiveFailure(error):
                    rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                    throw .transportFailed("\(error)")
                case let .retryableFailure(error):
                    lastError = error ?? lastError
                }
            }
        }
        rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
        if lastError == nil, blockedRemoteByTier {
            throw .remoteTransportRequiresPersonal
        }
        throw .transportFailed("\(lastError ?? .connectionClosed)")
    }

    func attemptDialTarget(
        _ target: ResolvedDialTarget,
        plan: PairingAttemptPlan,
        identityKey: NoisePrivateKey,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async -> DialTargetAttemptOutcome {
        var lastError: NetworkAdapterError?
        for dialHost in target.dialHosts {
            if Task.isCancelled {
                return .definitiveFailure(.connectionClosed)
            }
            if !target.effectiveRoute.isLocalNetwork, await !context.canUseRemoteRoutes() {
                return lastError == nil ? .blockedByTier : .retryableFailure(lastError)
            }
            let parameters = TransportPairingParameters(
                host: dialHost,
                port: target.port,
                hostPublicKey: plan.hostPublicKey,
                preSharedKey: plan.preSharedKey,
                clientName: context.clientName
            )
            let result = await attemptSinglePair(
                parameters: parameters,
                identityKey: identityKey,
                transportFactory: context.transportFactory,
                onProvisionalSAS: onProvisionalSAS
            )
            switch result {
            case let .success(transport):
                return .connected(transport)
            case let .failure(error):
                lastError = error
                if Task.isCancelled || isDefinitiveHostRejection(error) {
                    return .definitiveFailure(error)
                }
                if !error.isAddressReachabilityFailure {
                    return .retryableFailure(error)
                }
            }
        }
        return .retryableFailure(lastError)
    }

    func resolveDialTarget(
        _ route: TransportRoute,
        context: PairingExecutionContext
    ) async -> PairingDialResolution {
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork, await !context.canUseRemoteRoutes() {
            return .blockedByTier(staticRoute)
        }
        guard let hostPort = route.quicHostPort else {
            return .unresolvable(staticRoute)
        }
        let resolvedIPs = await (try? TailscaleAddressClassifier.resolveIPAddresses(
            forHost: hostPort.host,
            timeoutSeconds: 2.0,
            using: context.hostAddressResolver
        )) ?? []
        let effectiveRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: resolvedIPs)
        if !effectiveRoute.isLocalNetwork, await !context.canUseRemoteRoutes() {
            return .blockedByTier(effectiveRoute)
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(for: route, resolvedIPs: resolvedIPs) else {
            return .unresolvable(effectiveRoute)
        }
        return .ready(target)
    }

    func applyReclassifiedEndpoints(_ endpoints: [String], replacements: [String: String]) -> [String] {
        guard !replacements.isEmpty else {
            return endpoints
        }
        return endpoints.map { raw in
            if let parsed = try? Self.parseTransportRoute(raw),
               let replacement = replacements[parsed.canonicalString] {
                return replacement
            }
            return raw
        }
    }

    func attemptSinglePair(
        parameters: TransportPairingParameters,
        identityKey: NoisePrivateKey,
        transportFactory: QRScannerAdapter.TransportFactory,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async -> Result<any ClientTransportSession, NetworkAdapterError> {
        let transport = transportFactory(identityKey)
        do {
            _ = try await withTaskCancellationHandler {
                try await transport.pair(parameters: parameters, onProvisionalSAS: onProvisionalSAS)
            } onCancel: {
                Task { await transport.close() }
            }
            return .success(transport)
        } catch let error as NetworkAdapterError {
            await transport.close()
            return .failure(error)
        } catch {
            await transport.close()
            return .failure(.connectionFailed("\(error)"))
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
             .tailscalePeerDenied,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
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

    func rollbackNewIdentityIfNeeded(_ identity: ClientIdentityLoadResult, store: ClientIdentityStore) {
        if identity.didCreateNewKey {
            try? store.deleteStaticKey()
        }
    }

    static func stripIPv6Brackets(_ value: String) -> String {
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    static func decodePublicKey(_ raw: String) throws(ClientPairingError) -> NoisePublicKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try NoisePublicKey(rawBytes: NoiseEncoding.decodeBase64URL(trimmed))
        } catch {
            throw .invalidManualInput("Host public key must be a valid base64url X25519 key.")
        }
    }

    static func decodePreSharedKey(_ raw: String) throws(ClientPairingError) -> NoisePreSharedKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try NoisePreSharedKey(rawBytes: NoiseEncoding.decodeBase64URL(trimmed))
        } catch {
            throw .invalidManualInput("Pre-shared key must be a valid base64url 32-byte key.")
        }
    }

    func describeKeychainError(_ error: ClientKeychainError) -> String {
        switch error {
        case let .readFailed(message),
             let .writeFailed(message),
             let .deleteFailed(message),
             let .decodingFailed(message):
            message
        }
    }
}
