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
        } catch let NoiseError.unsupportedPairingVersion(version) {
            throw version < PairingPayload.currentVersion ? .hostAppOutdated : .clientAppOutdated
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
            case let .localNetwork(host, routePort):
                route = parsedRoute
                normalizedHost = host
                port = routePort
            case let .tailnet(tailnetRoute):
                route = parsedRoute
                normalizedHost = tailnetRoute.magicDNSName
                port = TailnetRoute.vetroPort
            case let .cloudflareNamedTunnel(hostname), let .cloudflareQuickTunnel(hostname):
                route = parsedRoute
                normalizedHost = hostname
                port = 443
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
            route = .localNetwork(host: strippedHost, port: parsedPort)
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
                return route
            }
            throw .invalidQRCode("invalid route endpoint")
        }
        let parsed = try parseHostPortEndpoint(trimmed)
        return .localNetwork(host: parsed.host, port: parsed.port)
    }

    func pairHost(
        request: PairingRequest,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver? = nil
    ) async throws(ClientPairingError) -> PairedHostRecord {
        let allowance = await context.hostAllowance(Self.hostPublicKey(of: request))
        let plan = try makePairingAttemptPlan(from: request, allowance: allowance)
        let identity = try loadIdentity(from: context.identityStore)

        let connection = try await executePairingHandshake(
            plan: plan,
            identity: identity,
            context: context,
            onProvisionalSAS: request.asksForCode ? onProvisionalSAS : nil
        )
        if case let .needsPersonal(denial) = await context.access(connection.route, toHost: plan.hostPublicKey) {
            await connection.transport.close()
            rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
            throw .routeNeedsPersonal(denial)
        }

        let record = PairedHostRecord(
            hostName: plan.hostName,
            publicKeyHex: plan.hostPublicKey.hexString,
            endpoints: plan.preservedEndpoints,
            pairedAtUnixSeconds: context.nowUnixSeconds,
            lastConnectedAtUnixSeconds: context.nowUnixSeconds,
            stableNodeID: plan.stableNodeID,
            signerLoginName: plan.signerLoginName,
            wakeMACAddresses: plan.wakeMACAddresses,
            biometricState: context.biometricState
        )

        let saved: PairedHostRecord
        do {
            saved = try await context.hostStore.saveHost(record)
        } catch {
            await connection.transport.close()
            if identity.didCreateNewKey {
                try? context.identityStore.deleteStaticKey()
            }
            throw .persistenceFailed(describeKeychainError(error))
        }

        await connection.transport.close()
        return saved
    }
}

extension QRScannerAdapter {
    struct PairingAttemptPlan {
        let dialRoutes: [TransportRoute]
        let routeDenial: RouteDenial?
        let preservedEndpoints: [String]
        let hostPublicKey: NoisePublicKey
        let preSharedKey: NoisePreSharedKey
        let hostName: String
        let stableNodeID: String?
        let signerLoginName: String?
        let wakeMACAddresses: [String]
    }

    enum PairingDialResolution {
        case ready(ResolvedDialTarget)
        case readyDualWSS(DualWSSDialTarget)
        case blockedByTier(RouteDenial)
        case unresolvable(TransportRoute)
    }

    enum DialTargetAttemptOutcome {
        case connected(any ClientTransportSession, route: TransportRoute)
        case blockedByTier(RouteDenial)
        case definitiveFailure(NetworkAdapterError)
        case retryableFailure(NetworkAdapterError?)
    }
}

extension QRScannerAdapter {
    static func hostPublicKey(of request: PairingRequest) -> NoisePublicKey {
        switch request {
        case let .qr(payload):
            payload.hostPublicKey
        case let .manual(parsed):
            parsed.hostPublicKey
        }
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
        allowance: HostAllowance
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
            let dialable = ordered.filter { routeAccess($0, for: allowance) == .allowed }
            let routeDenial = ordered.lazy.compactMap { route -> RouteDenial? in
                guard case let .needsPersonal(denial) = routeAccess(route, for: allowance) else {
                    return nil
                }
                return denial
            }.first
            if dialable.isEmpty {
                if let routeDenial {
                    throw .routeNeedsPersonal(routeDenial)
                }
                throw .invalidQRCode("no supported routes in payload")
            }
            return PairingAttemptPlan(
                dialRoutes: dialable,
                routeDenial: routeDenial,
                preservedEndpoints: canonicalPreserved,
                hostPublicKey: payload.hostPublicKey,
                preSharedKey: payload.preSharedKey,
                hostName: payload.hostName,
                stableNodeID: payload.stableNodeID,
                signerLoginName: payload.signerLoginName,
                wakeMACAddresses: payload.wakeMACAddresses
            )
        case let .manual(parsed):
            if case let .needsPersonal(denial) = routeAccess(parsed.route, for: allowance) {
                throw .routeNeedsPersonal(denial)
            }
            return PairingAttemptPlan(
                dialRoutes: [parsed.route],
                routeDenial: nil,
                preservedEndpoints: [parsed.formattedEndpoint],
                hostPublicKey: parsed.hostPublicKey,
                preSharedKey: parsed.preSharedKey,
                hostName: parsed.hostName,
                stableNodeID: nil,
                signerLoginName: nil,
                wakeMACAddresses: []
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

    func executePairingHandshake(
        plan: PairingAttemptPlan,
        identity: ClientIdentityLoadResult,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(ClientPairingError) -> (transport: any ClientTransportSession, route: TransportRoute) {
        var lastError: NetworkAdapterError?
        var routeDenial = plan.routeDenial
        var hasUnresolvedTailnetRoute = false
        var isDeniedByTailnetHost = false
        var cloudflareAuthFailure: (hostname: String, reason: CloudflareAccessFailureReason)?
        for route in plan.dialRoutes {
            if Task.isCancelled {
                rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                throw .transportFailed("Pairing cancelled.")
            }
            let resolution = await resolveDialTarget(route, hostKey: plan.hostPublicKey, context: context)
            if case .unresolvable(.tailnet) = resolution {
                hasUnresolvedTailnetRoute = true
            }
            let outcome = await dispatchPairingResolution(
                resolution,
                plan: plan,
                identityKey: identity.key,
                context: context,
                onProvisionalSAS: onProvisionalSAS
            )
            switch outcome {
            case let .connected(transport, route):
                return (transport, route)
            case let .blockedByTier(denial):
                routeDenial = routeDenial ?? denial
            case let .definitiveFailure(error):
                rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                throw .transportFailed(ClientPairingError.sentence(for: error))
            case let .retryableFailure(error):
                lastError = error ?? lastError
                if case .tailscalePeerDenied? = error {
                    isDeniedByTailnetHost = true
                }
                if let failure = extractCloudflareAccessFailure(from: error, route: route) {
                    cloudflareAuthFailure = failure
                }
            }
        }
        rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
        if let cloudflareAuthFailure {
            throw .cloudflareAccessRequired(
                hostname: cloudflareAuthFailure.hostname,
                reason: cloudflareAuthFailure.reason
            )
        }
        if isDeniedByTailnetHost {
            throw .tailnetPeerDenied
        }
        if let routeDenial, !hasUnresolvedTailnetRoute {
            throw .routeNeedsPersonal(routeDenial)
        }
        throw .transportFailed(ClientPairingError.sentence(for: lastError ?? .connectionClosed))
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
            let access = await context.access(target.effectiveRoute, toHost: plan.hostPublicKey)
            if case let .needsPersonal(denial) = access {
                return .blockedByTier(denial)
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
                return .connected(transport, route: target.effectiveRoute)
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
        hostKey: NoisePublicKey,
        context: PairingExecutionContext
    ) async -> PairingDialResolution {
        if route.isCloudflareTunnel {
            return await resolveCloudflareDialTarget(route, hostKey: hostKey, context: context)
        }
        if case let .needsPersonal(denial) = await context.access(route, toHost: hostKey) {
            return .blockedByTier(denial)
        }
        guard let endpoint = await route.quicDialEndpoint(tailnet: context.tailnetDialEndpoint) else {
            return .unresolvable(route)
        }
        let resolvedIPs = await (try? TailscaleAddressClassifier.resolveIPAddresses(
            forHost: endpoint.host,
            timeoutSeconds: 2.0,
            using: context.hostAddressResolver
        )) ?? []
        if case let .needsPersonal(denial) = await context.access(route, toHost: hostKey) {
            return .blockedByTier(denial)
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: route,
            port: endpoint.port,
            resolvedIPs: resolvedIPs
        ) else {
            return .unresolvable(route)
        }
        return .ready(target)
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
