import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

enum ClientPairingError: Error, Equatable, Sendable {
    case cameraPermissionDenied
    case invalidQRCode(String)
    case invalidManualInput(String)
    case expiredPayload
    case persistenceFailed(String)
    case transportFailed(String)
    case tierLimitReached

    var userMessage: String {
        switch self {
        case .cameraPermissionDenied:
            "Camera access is required to scan a Mac pairing QR code."
        case let .invalidQRCode(reason):
            "Invalid pairing QR code: \(reason)"
        case let .invalidManualInput(reason):
            reason
        case .expiredPayload:
            "This pairing code has expired. Generate a fresh offer on your Mac."
        case let .persistenceFailed(reason):
            "Could not save pairing credentials in Keychain: \(reason)"
        case let .transportFailed(reason):
            "Could not complete pairing handshake: \(reason)"
        case .tierLimitReached:
            "Free includes 1 paired Mac on local network. Upgrade to Vetro Personal for unlimited Macs."
        }
    }
}

struct ManualPairingInput: Equatable, Sendable {
    var hostAddress: String
    var portString: String
    var hostPublicKeyBase64URL: String
    var preSharedKeyBase64URL: String
    var hostName: String

    init(
        hostAddress: String = "",
        portString: String = "",
        hostPublicKeyBase64URL: String = "",
        preSharedKeyBase64URL: String = "",
        hostName: String = ""
    ) {
        self.hostAddress = hostAddress
        self.portString = portString
        self.hostPublicKeyBase64URL = hostPublicKeyBase64URL
        self.preSharedKeyBase64URL = preSharedKeyBase64URL
        self.hostName = hostName
    }
}

struct ParsedManualPairing: Equatable, Sendable {
    let host: String
    let port: UInt16
    let hostPublicKey: NoisePublicKey
    let preSharedKey: NoisePreSharedKey
    let hostName: String

    var formattedEndpoint: String {
        if host.contains(":") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }
}

enum PairingRequest: Equatable, Sendable {
    case qr(PairingPayload)
    case manual(ParsedManualPairing)
}

struct PairingExecutionContext: Sendable {
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let clientName: String
    let nowUnixSeconds: Int64
    let transportFactory: QRScannerAdapter.TransportFactory

    init(
        hostStore: PairedHostStore,
        identityStore: ClientIdentityStore,
        clientName: String,
        nowUnixSeconds: Int64,
        transportFactory: @escaping QRScannerAdapter.TransportFactory = { ClientQuicTransport(clientStaticKey: $0) }
    ) {
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.clientName = clientName
        self.nowUnixSeconds = nowUnixSeconds
        self.transportFactory = transportFactory
    }
}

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
        let normalizedHost = stripIPv6Brackets(rawHost)
        guard !normalizedHost.isEmpty, !normalizedHost.contains(",") else {
            throw .invalidManualInput("Host address is invalid.")
        }

        let trimmedPort = input.portString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(trimmedPort), port > 0 else {
            throw .invalidManualInput("Port must be between 1 and 65535.")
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
            hostPublicKey: hostKey,
            preSharedKey: psk,
            hostName: resolvedName
        )
    }

    static func parseEndpoint(_ raw: String) throws(ClientPairingError) -> (host: String, port: UInt16) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("://") {
            return try parseRouteEndpoint(trimmed)
        }
        return try parseHostPortEndpoint(trimmed)
    }

    private static func parseRouteEndpoint(_ raw: String) throws(ClientPairingError) -> (host: String, port: UInt16) {
        if let route = try? TransportRoute.parse(raw) {
            switch route {
            case let .localNetwork(host, port):
                return (host, port)
            case .tailscaleDirect, .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                throw .invalidQRCode("only LAN routes are supported in this release")
            }
        }
        if raw.lowercased().hasPrefix("lan://") {
            let remainder = String(raw.dropFirst(6))
            if remainder.hasPrefix("[") {
                return try parseBracketedIPv6Endpoint(remainder)
            }
        }
        throw .invalidQRCode("invalid route endpoint")
    }

    private static func parseHostPortEndpoint(_ trimmed: String) throws(ClientPairingError)
        -> (host: String, port: UInt16) {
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

    private static func parseBracketedIPv6Endpoint(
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

    func pairHost(
        request: PairingRequest,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver? = nil
    ) async throws(ClientPairingError) -> PairedHostRecord {
        let plan = try makePairingAttemptPlan(from: request)
        let identity = try loadIdentity(from: context.identityStore)
        let transport = context.transportFactory(identity.key)

        try await executePairingHandshake(
            plan: plan,
            transport: transport,
            identity: identity,
            context: context,
            onProvisionalSAS: onProvisionalSAS
        )

        let existingGroupID = await (try? context.hostStore.loadHosts())?
            .first(where: { $0.publicKeyHex == plan.hostPublicKey.hexString })?
            .groupID
        let record = PairedHostRecord(
            hostName: plan.hostName,
            publicKeyHex: plan.hostPublicKey.hexString,
            endpoints: plan.endpoints,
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

        return record
    }

    private struct PairingAttemptPlan {
        let primaryHost: String
        let primaryPort: UInt16
        let endpoints: [String]
        let hostPublicKey: NoisePublicKey
        let preSharedKey: NoisePreSharedKey
        let hostName: String
    }

    private func makePairingAttemptPlan(from request: PairingRequest) throws(ClientPairingError) -> PairingAttemptPlan {
        switch request {
        case let .qr(payload):
            guard let firstEndpoint = payload.endpoints.first else {
                throw .invalidQRCode("no endpoints in payload")
            }
            let parsed = try Self.parseEndpoint(firstEndpoint)
            return PairingAttemptPlan(
                primaryHost: parsed.host,
                primaryPort: parsed.port,
                endpoints: payload.endpoints,
                hostPublicKey: payload.hostPublicKey,
                preSharedKey: payload.preSharedKey,
                hostName: payload.hostName
            )
        case let .manual(parsed):
            return PairingAttemptPlan(
                primaryHost: parsed.host,
                primaryPort: parsed.port,
                endpoints: [parsed.formattedEndpoint],
                hostPublicKey: parsed.hostPublicKey,
                preSharedKey: parsed.preSharedKey,
                hostName: parsed.hostName
            )
        }
    }

    private func loadIdentity(from store: ClientIdentityStore) throws(ClientPairingError) -> ClientIdentityLoadResult {
        do {
            return try store.loadOrCreateStaticKey()
        } catch {
            throw .persistenceFailed(describeKeychainError(error))
        }
    }

    private func executePairingHandshake(
        plan: PairingAttemptPlan,
        transport: any ClientTransportSession,
        identity: ClientIdentityLoadResult,
        context: PairingExecutionContext,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(ClientPairingError) {
        let parameters = TransportPairingParameters(
            host: plan.primaryHost,
            port: plan.primaryPort,
            hostPublicKey: plan.hostPublicKey,
            preSharedKey: plan.preSharedKey,
            clientName: context.clientName
        )
        do {
            _ = try await transport.pair(parameters: parameters, onProvisionalSAS: onProvisionalSAS)
        } catch {
            await transport.close()
            if identity.didCreateNewKey {
                try? context.identityStore.deleteStaticKey()
            }
            throw .transportFailed("\(error)")
        }
    }

    private static func stripIPv6Brackets(_ value: String) -> String {
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    private static func decodePublicKey(_ raw: String) throws(ClientPairingError) -> NoisePublicKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try NoisePublicKey(rawBytes: NoiseEncoding.decodeBase64URL(trimmed))
        } catch {
            throw .invalidManualInput("Host public key must be a valid base64url X25519 key.")
        }
    }

    private static func decodePreSharedKey(_ raw: String) throws(ClientPairingError) -> NoisePreSharedKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try NoisePreSharedKey(rawBytes: NoiseEncoding.decodeBase64URL(trimmed))
        } catch {
            throw .invalidManualInput("Pre-shared key must be a valid base64url 32-byte key.")
        }
    }

    private func describeKeychainError(_ error: ClientKeychainError) -> String {
        switch error {
        case let .readFailed(message),
             let .writeFailed(message),
             let .deleteFailed(message),
             let .decodingFailed(message):
            message
        }
    }
}
