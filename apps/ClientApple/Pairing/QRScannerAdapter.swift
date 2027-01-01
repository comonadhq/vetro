import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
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
            throw .invalidManualInput("The address is empty. Copy it from Vetro on the Mac.")
        }
        let route: TransportRoute
        let normalizedHost: String
        let port: UInt16
        if rawHost.contains("://") {
            let parsedRoute: TransportRoute
            do {
                parsedRoute = try parseTransportRoute(rawHost)
            } catch {
                throw .invalidManualInput("This address is not correct. Copy it from Vetro on the Mac.")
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
            let trimmedPort = input.portString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedPort = UInt16(trimmedPort), parsedPort > 0 else {
                throw .invalidManualInput("This port is not correct. Copy it from Vetro on the Mac.")
            }
            guard let localRoute = localRoute(host: stripIPv6Brackets(rawHost), port: parsedPort) else {
                throw .invalidManualInput("This address is not correct. Copy it from Vetro on the Mac.")
            }
            normalizedHost = stripIPv6Brackets(rawHost)
            port = parsedPort
            route = localRoute
        }

        let trimmedName = input.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? normalizedHost : trimmedName
        guard resolvedName.count <= PairingPayload.maxHostNameLength else {
            throw .invalidManualInput(
                "This name is too long. Use \(PairingPayload.maxHostNameLength) characters or fewer."
            )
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
        guard let route = localRoute(host: parsed.host, port: parsed.port) else {
            throw .invalidQRCode("invalid route endpoint")
        }
        return route
    }

    private static func localRoute(host: String, port: UInt16) -> TransportRoute? {
        let route = TransportRoute.localNetwork(host: host, port: port)
        guard TransportRoute.isSafeHost(host), (try? TransportRoute.parse(route.canonicalString)) != nil else {
            return nil
        }
        return route
    }

    func pairHost(
        request: PairingRequest,
        isPasted: Bool = false,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver? = nil
    ) async throws(ClientPairingError) -> PairedHostRecord {
        var plan = try makePairingAttemptPlan(from: request)
        plan.isPasted = isPasted
        let identity = try loadIdentity(from: context.identityStore)

        let connection = try await executePairingHandshake(
            plan: plan,
            identity: identity,
            context: context,
            onProvisionalSAS: onProvisionalSAS
        )

        let hostPublicKeyHex = plan.hostPublicKey.hexString
        let didEnrollToken: Bool
        let biometricBinding: PairingBiometricBinding
        if let enroll = context.enrollBiometricToken {
            didEnrollToken = enroll(hostPublicKeyHex)
            if !didEnrollToken {
                context.deleteBiometricToken?(hostPublicKeyHex)
            }
            biometricBinding = didEnrollToken ? .currentSetToken(stateHash: context.biometricState) : .none
        } else {
            didEnrollToken = false
            biometricBinding = context.biometricState.map(PairingBiometricBinding.legacyStateHash) ?? .none
        }

        let record = PairedHostRecord(
            hostName: plan.hostName,
            publicKeyHex: hostPublicKeyHex,
            endpoints: plan.preservedEndpoints,
            pairedAtUnixSeconds: context.nowUnixSeconds,
            lastConnectedAtUnixSeconds: context.nowUnixSeconds,
            stableNodeID: plan.stableNodeID,
            signerLoginName: plan.signerLoginName,
            wakeMACAddresses: plan.wakeMACAddresses,
            biometricBinding: biometricBinding,
            addressTimes: Dictionary(
                plan.preservedEndpoints.map { ($0, context.nowUnixSeconds) },
                uniquingKeysWith: { first, _ in first }
            ),
            typedEndpoint: plan.isTyped ? plan.preservedEndpoints.first : nil
        )

        let saved: PairedHostRecord
        do {
            saved = try await context.hostStore.saveHost(record)
        } catch {
            await connection.transport.close()
            if didEnrollToken {
                context.deleteBiometricToken?(hostPublicKeyHex)
            }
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
        let preservedEndpoints: [String]
        let hostPublicKey: NoisePublicKey
        let preSharedKey: NoisePreSharedKey
        let hostName: String
        let stableNodeID: String?
        let signerLoginName: String?
        let wakeMACAddresses: [String]
        let isTyped: Bool
        var isPasted = false

        func asksForCode(over route: TransportRoute) -> Bool {
            guard case .cloudflareQuickTunnel = route else {
                return isTyped || isPasted
            }
            return true
        }
    }

    enum PairingDialResolution {
        case ready(ResolvedDialTarget)
        case readyDualWSS(DualWSSDialTarget)
        case unresolvable(TransportRoute)
    }

    enum DialTargetAttemptOutcome {
        case connected(any ClientTransportSession, route: TransportRoute)
        case definitiveFailure(NetworkAdapterError)
        case retryableFailure(NetworkAdapterError?)
    }
}

extension QRScannerAdapter {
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

    func makePairingAttemptPlan(from request: PairingRequest) throws(ClientPairingError) -> PairingAttemptPlan {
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
            return PairingAttemptPlan(
                dialRoutes: ordered,
                preservedEndpoints: canonicalPreserved,
                hostPublicKey: payload.hostPublicKey,
                preSharedKey: payload.preSharedKey,
                hostName: payload.hostName,
                stableNodeID: payload.stableNodeID,
                signerLoginName: payload.signerLoginName,
                wakeMACAddresses: payload.wakeMACAddresses,
                isTyped: request.isTyped
            )
        case let .manual(parsed):
            return PairingAttemptPlan(
                dialRoutes: [parsed.route],
                preservedEndpoints: [parsed.formattedEndpoint],
                hostPublicKey: parsed.hostPublicKey,
                preSharedKey: parsed.preSharedKey,
                hostName: parsed.hostName,
                stableNodeID: nil,
                signerLoginName: nil,
                wakeMACAddresses: [],
                isTyped: request.isTyped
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
        var results = PairingRouteResults()
        for route in plan.dialRoutes {
            if Task.isCancelled {
                rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                throw .transportFailed("Pairing cancelled.")
            }
            let hasShownCode = Mutex(false)
            let showCode: ClientQuicTransport.ProvisionalSASObserver = { code in
                hasShownCode.withLock { $0 = true }
                await onProvisionalSAS?(code)
            }
            let outcome = await dispatchPairingResolution(
                resolveDialTarget(route, context: context),
                plan: plan,
                identityKey: identity.key,
                context: context,
                onProvisionalSAS: plan.asksForCode(over: route) ? showCode : nil
            )
            switch outcome {
            case let .connected(transport, route):
                return (transport, route)
            case let .definitiveFailure(error):
                rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                throw .failure(for: error)
            case let .retryableFailure(error):
                let didShowCode = hasShownCode.withLock { $0 }
                if didShowCode {
                    results = PairingRouteResults()
                }
                results.note(error, cloudflare: extractCloudflareAccessFailure(from: error, route: route))
                if didShowCode {
                    rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
                    throw results.failureAfterCode
                }
            }
        }
        rollbackNewIdentityIfNeeded(identity, store: context.identityStore)
        if results.failure == .unreached, let route = plan.dialRoutes.first,
           plan.dialRoutes.allSatisfy(\.isCloudflareTunnel) {
            throw .transportFailed(ConnectionProblem.noAnswer(at: route))
        }
        throw results.failure
    }

    func attemptDialTarget(
        _ target: ResolvedDialTarget,
        plan: PairingAttemptPlan,
        identityKey: NoisePrivateKey,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async -> DialTargetAttemptOutcome {
        var firstRefusal: NetworkAdapterError?
        var lastError: NetworkAdapterError?
        let hasShownCode = Mutex(false)
        let showCode = onProvisionalSAS.map { show -> ClientQuicTransport.ProvisionalSASObserver in
            { code in
                hasShownCode.withLock { $0 = true }
                await show(code)
            }
        }
        for dialHost in target.dialHosts {
            if Task.isCancelled {
                return .definitiveFailure(.connectionClosed)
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
                onProvisionalSAS: showCode
            )
            switch result {
            case let .success(transport):
                return .connected(transport, route: target.effectiveRoute)
            case let .failure(answer):
                let error = answer.heard(over: target.effectiveRoute)
                if Task.isCancelled || isDefinitiveHostRejection(error) {
                    return .definitiveFailure(error)
                }
                if hasShownCode.withLock({ $0 }) {
                    return .retryableFailure(error)
                }
                if !error.isAddressReachabilityFailure {
                    firstRefusal = firstRefusal ?? error
                }
                lastError = error
            }
        }
        return .retryableFailure(firstRefusal ?? lastError)
    }

    func resolveDialTarget(
        _ route: TransportRoute,
        context: PairingExecutionContext
    ) async -> PairingDialResolution {
        if route.isCloudflareTunnel {
            return await resolveCloudflareDialTarget(route, context: context)
        }
        guard let endpoint = await route.quicDialEndpoint(tailnet: context.tailnetDialEndpoint) else {
            return .unresolvable(route)
        }
        let resolvedIPs = await (try? TailscaleAddressClassifier.resolveIPAddresses(
            forHost: endpoint.host,
            timeoutSeconds: 2.0,
            using: context.hostAddressResolver
        )) ?? []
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
            throw .invalidManualInput("The Mac Key is not complete. Copy it again from Vetro on the Mac.")
        }
    }

    static func decodePreSharedKey(_ raw: String) throws(ClientPairingError) -> NoisePreSharedKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try NoisePreSharedKey(rawBytes: NoiseEncoding.decodeBase64URL(trimmed))
        } catch {
            throw .invalidManualInput("The One-Time Key is not complete. Copy it again from Vetro on the Mac.")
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
