import CoreProtocol
import CryptoNoise
import Foundation
import RateControl
import TransportCore

struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextBytes(maxLength: Int) -> Data {
        let length = Int(next() % UInt64(maxLength + 1))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(length)
        var remaining = length
        while remaining > 0 {
            var word = next()
            let take = min(remaining, 8)
            for _ in 0 ..< take {
                bytes.append(UInt8(truncatingIfNeeded: word))
                word >>= 8
            }
            remaining -= take
        }
        return Data(bytes)
    }

    mutating func nextIndex(below count: Int) -> Int {
        Int(next() % UInt64(count))
    }

    mutating func nextString(from alphabet: [Character], maxLength: Int) -> String {
        let length = 1 + nextIndex(below: maxLength)
        return String((0 ..< length).map { _ in alphabet[nextIndex(below: alphabet.count)] })
    }

    mutating func mutate(_ seed: [UInt8], alphabet: [UInt8]) -> [UInt8] {
        var bytes = seed
        for _ in 0 ... nextIndex(below: 4) {
            let position = nextIndex(below: bytes.count + 1)
            let byte = next() & 1 == 0
                ? alphabet[nextIndex(below: alphabet.count)]
                : UInt8(truncatingIfNeeded: next())
            switch nextIndex(below: 3) {
            case 0 where position < bytes.count:
                bytes[position] = byte
            case 1:
                bytes.insert(byte, at: position)
            case 2 where position < bytes.count:
                bytes.remove(at: position)
            default:
                break
            }
        }
        return bytes
    }
}

private struct FuzzConfig {
    let iterations: Int
    let seed: UInt64

    static func parse(arguments: [String]) -> Self {
        var iterations = 10000
        var seed: UInt64 = 20_261_130
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--iterations", index + 1 < arguments.count, let parsed = Int(arguments[index + 1]), parsed > 0 {
                iterations = parsed
                index += 2
            } else if arg == "--seed", index + 1 < arguments.count, let parsed = UInt64(arguments[index + 1]) {
                seed = parsed
                index += 2
            } else {
                index += 1
            }
        }
        return Self(iterations: iterations, seed: seed)
    }
}

@main
struct VetroFuzzCLI {
    static func main() throws {
        let config = FuzzConfig.parse(arguments: CommandLine.arguments)
        let summary = try runFuzzLoop(config: config)
        print(summary)
    }

    private static func runFuzzLoop(config: FuzzConfig) throws -> String {
        var rng = SplitMix64(seed: config.seed)
        let hostStatic = NoisePrivateKey()
        let psk = NoisePreSharedKey.generate()
        var session = try makeSession(hostStatic: hostStatic, psk: psk)
        var suite = try SeededFeatureFuzzSuite(seed: config.seed)
        var counts = FuzzSummaryCounts()

        for iteration in 0 ..< config.iterations {
            let randomData = rng.nextBytes(maxLength: 256)
            counts.acceptedDecodings += fuzzParsers(randomData)
            fuzzNoise(randomData, hostStatic: hostStatic, psk: psk, session: &session, iteration: iteration)
            fuzzRateControl(rng: &rng)
            fuzzFailoverPlanner(rng: &rng)
            suite.step(counts: &counts)
        }
        return counts.formatLine(config: config, nonceStable: session.receiveNonce == 0)
    }
}

private struct SeededFeatureFuzzSuite {
    var pairingRNG: SplitMix64
    var signInRNG: SplitMix64
    var productivityRNG: SplitMix64
    var powerResourcesRNG: SplitMix64
    var careControlRNG: SplitMix64
    var featureNegotiationRNG: SplitMix64
    var hostRemoteUpdateRNG: SplitMix64
    var wakeOnLANRNG: SplitMix64
    var biometricUnlockRNG: SplitMix64
    var menuCommandRNG: SplitMix64
    var typedTextRNG: SplitMix64
    var cleanupRNG: SplitMix64
    var windowsRNG: SplitMix64
    var touchMessageRNG: SplitMix64
    var approvalRNG: SplitMix64
    var cloudflareSignInRNG: SplitMix64
    var hostAddressRNG: SplitMix64
    var wordLineRNG: SplitMix64
    var keyLabelRNG: SplitMix64

    let pairingFuzz: PairingFuzz
    let signInFuzz: SignInRequestFuzz
    let productivityFuzz: MediaProductivityFuzz
    let powerResourcesFuzz: PowerResourcesFuzz
    let careControlFuzz: CareControlFuzz
    let featureNegotiationFuzz: FeatureNegotiationFuzz
    let hostRemoteUpdateFuzz: HostRemoteUpdateFuzz
    let wakeOnLANFuzz: WakeOnLANFuzz
    let biometricUnlockFuzz: BiometricUnlockFuzz
    let menuCommandFuzz: MenuCommandFuzz
    let typedTextFuzz: TypedTextFuzz
    let hostAddressFuzz: HostAddressFuzz
    let cleanupFuzz: CleanupFuzz
    let windowsFuzz: WindowsFuzz
    let touchMessageFuzz: TouchMessageFuzz
    let approvalFuzz: ApprovalFuzz
    let wordLineFuzz: WordLineFuzz
    let keyLabelFuzz = KeyLabelFuzz()
    let cloudflareSignInFuzz = CloudflareSignInFuzz()

    init(seed: UInt64) throws {
        pairingRNG = SplitMix64(seed: seed ^ PairingFuzz.streamSalt)
        signInRNG = SplitMix64(seed: seed ^ SignInRequestFuzz.streamSalt)
        productivityRNG = SplitMix64(seed: seed ^ MediaProductivityFuzz.streamSalt)
        powerResourcesRNG = SplitMix64(seed: seed ^ PowerResourcesFuzz.streamSalt)
        careControlRNG = SplitMix64(seed: seed ^ CareControlFuzz.streamSalt)
        featureNegotiationRNG = SplitMix64(seed: seed ^ FeatureNegotiationFuzz.streamSalt)
        hostRemoteUpdateRNG = SplitMix64(seed: seed ^ HostRemoteUpdateFuzz.streamSalt)
        wakeOnLANRNG = SplitMix64(seed: seed ^ WakeOnLANFuzz.streamSalt)
        biometricUnlockRNG = SplitMix64(seed: seed ^ BiometricUnlockFuzz.streamSalt)
        menuCommandRNG = SplitMix64(seed: seed ^ MenuCommandFuzz.streamSalt)
        typedTextRNG = SplitMix64(seed: seed ^ TypedTextFuzz.streamSalt)
        cleanupRNG = SplitMix64(seed: seed ^ CleanupFuzz.streamSalt)
        windowsRNG = SplitMix64(seed: seed ^ WindowsFuzz.streamSalt)
        touchMessageRNG = SplitMix64(seed: seed ^ TouchMessageFuzz.streamSalt)
        approvalRNG = SplitMix64(seed: seed ^ ApprovalFuzz.streamSalt)
        cloudflareSignInRNG = SplitMix64(seed: seed ^ CloudflareSignInFuzz.streamSalt)
        hostAddressRNG = SplitMix64(seed: seed ^ HostAddressFuzz.streamSalt)
        wordLineRNG = SplitMix64(seed: seed ^ WordLineFuzz.streamSalt)
        keyLabelRNG = SplitMix64(seed: seed ^ KeyLabelFuzz.streamSalt)
        pairingFuzz = try PairingFuzz(rng: &pairingRNG)
        signInFuzz = try SignInRequestFuzz()
        productivityFuzz = try MediaProductivityFuzz()
        powerResourcesFuzz = try PowerResourcesFuzz()
        careControlFuzz = try CareControlFuzz()
        featureNegotiationFuzz = try FeatureNegotiationFuzz()
        hostRemoteUpdateFuzz = try HostRemoteUpdateFuzz()
        wakeOnLANFuzz = try WakeOnLANFuzz()
        biometricUnlockFuzz = try BiometricUnlockFuzz()
        menuCommandFuzz = try MenuCommandFuzz()
        typedTextFuzz = try TypedTextFuzz()
        hostAddressFuzz = try HostAddressFuzz()
        cleanupFuzz = try CleanupFuzz()
        windowsFuzz = try WindowsFuzz()
        touchMessageFuzz = try TouchMessageFuzz()
        approvalFuzz = try ApprovalFuzz()
        wordLineFuzz = try WordLineFuzz()
    }

    mutating func step(counts: inout FuzzSummaryCounts) {
        pairingFuzz.roundTripGeneratedPayload(rng: &pairingRNG)
        counts.seededPairingDecodes += pairingFuzz.decodeMutatedSeed(rng: &pairingRNG)
        signInFuzz.roundTripGeneratedRequest(rng: &signInRNG)
        counts.seededSignInDecodes += signInFuzz.decodeMutatedSeed(rng: &signInRNG)
        counts.approvalURLPasses += signInFuzz.checkMutatedApprovalURL(rng: &signInRNG)
        productivityFuzz.roundTripGenerated(rng: &productivityRNG)
        counts.seededProductivityDecodes += productivityFuzz.decodeMutatedSeeds(rng: &productivityRNG)
        powerResourcesFuzz.roundTripGenerated(rng: &powerResourcesRNG)
        counts.seededPowerResourcesDecodes += powerResourcesFuzz.decodeMutatedSeeds(rng: &powerResourcesRNG)
        careControlFuzz.roundTripGeneratedPreview(rng: &careControlRNG)
        careControlFuzz.roundTripGeneratedAppList(rng: &careControlRNG)
        counts.seededCarePreviewDecodes += careControlFuzz.decodeMutatedPreview(rng: &careControlRNG)
        counts.seededCareAppListDecodes += careControlFuzz.decodeMutatedAppList(rng: &careControlRNG)
        counts.seededCareControlDecodes += careControlFuzz.decodeMutatedControl(rng: &careControlRNG)
        featureNegotiationFuzz.roundTripGenerated(rng: &featureNegotiationRNG)
        counts.seededFeatureNegotiationDecodes += featureNegotiationFuzz.decodeMutatedSeeds(
            rng: &featureNegotiationRNG
        )
        hostRemoteUpdateFuzz.roundTripGenerated(rng: &hostRemoteUpdateRNG)
        counts.seededHostRemoteUpdateDecodes += hostRemoteUpdateFuzz.decodeMutatedSeeds(rng: &hostRemoteUpdateRNG)
        wakeOnLANFuzz.roundTripGenerated(rng: &wakeOnLANRNG)
        counts.seededWakeOnLANDecodes += wakeOnLANFuzz.decodeMutatedSeeds(rng: &wakeOnLANRNG)
        biometricUnlockFuzz.roundTripGenerated(rng: &biometricUnlockRNG)
        counts.seededBiometricUnlockDecodes += biometricUnlockFuzz.decodeMutatedSeeds(rng: &biometricUnlockRNG)
        menuCommandFuzz.roundTripGenerated(rng: &menuCommandRNG)
        counts.seededMenuCommandDecodes += menuCommandFuzz.decodeMutatedSeeds(rng: &menuCommandRNG)
        typedTextFuzz.roundTripGenerated(rng: &typedTextRNG)
        counts.seededTypedTextDecodes += typedTextFuzz.decodeMutatedSeeds(rng: &typedTextRNG)
        hostAddressFuzz.roundTripGenerated(rng: &hostAddressRNG)
        counts.seededHostAddressDecodes += hostAddressFuzz.decodeMutatedSeeds(rng: &hostAddressRNG)
        cleanupFuzz.roundTripGenerated(rng: &cleanupRNG)
        counts.seededCleanupDecodes += cleanupFuzz.decodeMutatedSeeds(rng: &cleanupRNG)
        windowsFuzz.roundTripGenerated(rng: &windowsRNG)
        counts.seededWindowsDecodes += windowsFuzz.decodeMutatedSeeds(rng: &windowsRNG)
        touchMessageFuzz.roundTripGenerated(rng: &touchMessageRNG)
        counts.seededTouchMessageDecodes += touchMessageFuzz.decodeMutatedSeeds(rng: &touchMessageRNG)
        counts.seededApprovalDecodes += approvalFuzz.decodeMutatedSeeds(rng: &approvalRNG)
        wordLineFuzz.roundTripGenerated(rng: &wordLineRNG)
        counts.seededWordLineDecodes += wordLineFuzz.decodeMutatedSeeds(rng: &wordLineRNG)
        keyLabelFuzz.roundTripGenerated(rng: &keyLabelRNG)
        counts.seededKeyLabelDecodes += keyLabelFuzz.decodeMutatedSeeds(rng: &keyLabelRNG)
        counts.cloudflareSignInPasses += cloudflareSignInFuzz.fuzzMutatedSignInURL(rng: &cloudflareSignInRNG)
        counts.cloudflareSignInPasses += cloudflareSignInFuzz.fuzzMutatedOriginCert(rng: &cloudflareSignInRNG)
        counts.cloudflareSignInPasses += cloudflareSignInFuzz.fuzzMutatedCredentials(rng: &cloudflareSignInRNG)
    }
}

private struct FuzzSummaryCounts {
    var acceptedDecodings = 0
    var seededPairingDecodes = 0
    var seededSignInDecodes = 0
    var seededProductivityDecodes = 0
    var seededPowerResourcesDecodes = 0
    var seededCarePreviewDecodes = 0
    var seededCareAppListDecodes = 0
    var seededCareControlDecodes = 0
    var seededFeatureNegotiationDecodes = 0
    var seededHostRemoteUpdateDecodes = 0
    var seededWakeOnLANDecodes = 0
    var seededBiometricUnlockDecodes = 0
    var seededMenuCommandDecodes = 0
    var seededTypedTextDecodes = 0
    var seededHostAddressDecodes = 0
    var seededCleanupDecodes = 0
    var seededWindowsDecodes = 0
    var seededTouchMessageDecodes = 0
    var seededApprovalDecodes = 0
    var seededWordLineDecodes = 0
    var seededKeyLabelDecodes = 0
    var approvalURLPasses = 0
    var cloudflareSignInPasses = 0

    func formatLine(config: FuzzConfig, nonceStable: Bool) -> String {
        "VetroFuzz OK: \(config.iterations) iterations, seed=\(config.seed), "
            + "validRandomDecodes=\(acceptedDecodings), nonceStable=\(nonceStable), "
            + "seededPairingDecodes=\(seededPairingDecodes), seededSignInDecodes=\(seededSignInDecodes), "
            + "seededProductivityDecodes=\(seededProductivityDecodes), "
            + "seededPowerResourcesDecodes=\(seededPowerResourcesDecodes), "
            + "seededCarePreviewDecodes=\(seededCarePreviewDecodes), "
            + "seededCareAppListDecodes=\(seededCareAppListDecodes), "
            + "seededCareControlDecodes=\(seededCareControlDecodes), "
            + "seededFeatureNegotiationDecodes=\(seededFeatureNegotiationDecodes), "
            + "seededHostRemoteUpdateDecodes=\(seededHostRemoteUpdateDecodes), "
            + "seededWakeOnLANDecodes=\(seededWakeOnLANDecodes), "
            + "seededBiometricUnlockDecodes=\(seededBiometricUnlockDecodes), "
            + "seededMenuCommandDecodes=\(seededMenuCommandDecodes), "
            + "seededTypedTextDecodes=\(seededTypedTextDecodes), "
            + "seededHostAddressDecodes=\(seededHostAddressDecodes), "
            + "seededCleanupDecodes=\(seededCleanupDecodes), "
            + "seededWindowsDecodes=\(seededWindowsDecodes), "
            + "seededTouchMessageDecodes=\(seededTouchMessageDecodes), "
            + "seededApprovalDecodes=\(seededApprovalDecodes), "
            + "seededWordLineDecodes=\(seededWordLineDecodes), "
            + "seededKeyLabelDecodes=\(seededKeyLabelDecodes), "
            + "approvalURLPasses=\(approvalURLPasses), cloudflareSignInPasses=\(cloudflareSignInPasses)"
    }
}

extension VetroFuzzCLI {
    private static func fuzzParsers(_ data: Data) -> Int {
        var validCount = 0
        var streamBuffer = data
        if let frames = try? WireFrame.extractFrames(from: &streamBuffer) {
            validCount += frames.count
        }
        if let control = try? ControlMessage.decode(data),
           let reencoded = try? control.encode(),
           let redecoded = try? ControlMessage.decode(reencoded) {
            precondition(redecoded == control, "ControlMessage round-trip law failed.")
            validCount += 1
        }
        if let input = try? InputEvent.decode(data),
           let reencoded = try? input.encode(),
           let redecoded = try? InputEvent.decode(reencoded) {
            precondition(redecoded == input, "InputEvent round-trip law failed.")
            validCount += 1
        }
        if let surfaceInput = try? SurfaceInput.decode(data),
           let reencoded = try? surfaceInput.encode(),
           let redecoded = try? SurfaceInput.decode(reencoded) {
            precondition(redecoded == surfaceInput, "SurfaceInput round-trip law failed.")
            validCount += 1
        }
        if let video = try? VideoFramePacket.decode(data),
           let reencoded = try? video.encode(),
           let redecoded = try? VideoFramePacket.decode(reencoded) {
            precondition(redecoded == video, "VideoFramePacket round-trip law failed.")
            validCount += 1
        }
        if let audio = try? AudioFramePacket.decode(data),
           let reencoded = try? audio.encode(),
           let redecoded = try? AudioFramePacket.decode(reencoded) {
            precondition(redecoded == audio, "AudioFramePacket round-trip law failed.")
            validCount += 1
        }
        if let bulk = try? BulkFrame.decode(data),
           let reencoded = try? bulk.encode(),
           let redecoded = try? BulkFrame.decode(reencoded) {
            precondition(redecoded == bulk, "BulkFrame round-trip law failed.")
            validCount += 1
        }
        if let text = String(bytes: data, encoding: .utf8) {
            _ = try? PairingPayload.decodeURI(text, nowUnixSeconds: 1_700_000_000)
            _ = try? TransportRoute.parse(text)
            _ = SignInRequestFuzz.checkApprovalURLLaw(text)
            _ = CloudflareSignInFuzz.checkSignInURLLaw(text)
            _ = parseOriginCertPEM(text)
            _ = CloudflareTunnelCredentials.decode(from: data)
        }
        return validCount
    }

    private static func fuzzNoise(
        _ data: Data,
        hostStatic: NoisePrivateKey,
        psk: NoisePreSharedKey,
        session: inout TransportSession,
        iteration: Int
    ) {
        if var responder = try? HandshakeState(
            pattern: .ikPSK2,
            role: .responder,
            localStatic: hostStatic,
            preSharedKey: psk
        ) {
            _ = try? responder.readMessage(data)
        }

        let nonceBefore = session.receiveNonce
        let opened = try? session.decrypt(data)
        precondition(
            opened == nil && session.receiveNonce == nonceBefore,
            "Random bytes decrypted or mutated receiveNonce at iteration \(iteration)."
        )
    }

    private static func fuzzRateControl(rng: inout SplitMix64) {
        var controller = AdaptiveRateController(profile: .cloudflareTunnel)
        let rtt = Double(rng.next() % 1000)
        let pending = Int(rng.next() % 6)
        let loss = Double(rng.next() % 100) / 100.0
        let decision = controller.evaluate(
            CongestionSnapshot(rttMs: rtt, pendingMediaFrames: pending, packetLossRatio: loss)
        )
        precondition(
            decision.targetBitrateBps >= controller.profile.minBitrateBps
                && decision.targetBitrateBps <= controller.profile.maxBitrateBps,
            "Bitrate escaped profile bounds."
        )
    }

    private static func fuzzFailoverPlanner(rng: inout SplitMix64) {
        guard let tailnetRoute = try? TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net") else {
            preconditionFailure("Fixed tailnet route failed to parse.")
        }
        let pool: [TransportRoute] = [
            .localNetwork(host: "192.168.1.10", port: 54321),
            .tailnet(tailnetRoute),
            .cloudflareNamedTunnel(hostname: "studio.example.com"),
            .cloudflareQuickTunnel(hostname: "quick-fox.trycloudflare.com")
        ]
        let mask = rng.next() & 0xF
        var selected: [TransportRoute] = []
        for (idx, route) in pool.enumerated() where (mask & (UInt64(1) << idx)) != 0 {
            selected.append(route)
        }
        if var planner = try? FailoverPlanner(
            routes: selected,
            baseBackoffMs: 100,
            maxBackoffMs: 400,
            maxCycles: 3
        ) {
            if let first = try? planner.nextCycle() {
                precondition(first.cycleDelayMs == 0, "First failover cycle must have zero backoff.")
                for pair in zip(first.attempts, first.attempts.dropFirst()) {
                    precondition(
                        pair.0.route.priorityRank <= pair.1.route.priorityRank,
                        "FailoverPlanner violated priority ordering."
                    )
                }
            }
            if let second = try? planner.nextCycle() {
                precondition(second.cycleDelayMs <= 400, "Failover backoff exceeded maxBackoffMs.")
            }
            planner.resetForNetworkChange()
            if let resetFirst = try? planner.nextCycle() {
                precondition(resetFirst.cycleDelayMs == 0, "Reset failover cycle must restart at zero backoff.")
            }
        }
    }

    private static func makeSession(
        hostStatic: NoisePrivateKey,
        psk: NoisePreSharedKey
    ) throws -> TransportSession {
        let clientStatic = NoisePrivateKey()
        var initiator = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: clientStatic,
            remoteStatic: hostStatic.publicKey,
            preSharedKey: psk
        )
        var responder = try HandshakeState(
            pattern: .ikPSK2,
            role: .responder,
            localStatic: hostStatic,
            preSharedKey: psk
        )
        let msg1 = try initiator.writeMessage()
        _ = try responder.readMessage(msg1)
        let msg2 = try responder.writeMessage()
        _ = try initiator.readMessage(msg2)
        return try responder.finalize()
    }
}
