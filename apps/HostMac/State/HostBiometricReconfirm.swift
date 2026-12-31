import CoreProtocol
import CryptoNoise
import Foundation

struct BiometricReconfirmPrompt: Equatable, Identifiable, Sendable {
    let requestID: UUID
    let sessionID: UUID
    let peerPublicKey: NoisePublicKey
    let clientName: String

    var id: UUID { requestID }
}

enum BiometricReconfirmReceiveOutcome: Equatable, Sendable {
    case shown(BiometricReconfirmPrompt)
    case refused(BiometricReconfirmStatus)
}

struct HostBiometricReconfirm: Equatable, Sendable {
    static let promptLifetime = Duration.seconds(Int64(BiometricReconfirmMessage.promptLifetimeSeconds))

    private(set) var prompt: BiometricReconfirmPrompt?
    private var attempts = SlidingWindow(
        limit: BiometricReconfirmMessage.maxAttemptsPerMinute,
        length: .seconds(60)
    )

    mutating func receive(
        _ incoming: BiometricReconfirmPrompt,
        isScreenUnlocked: Bool,
        isPeerPaired: Bool,
        at now: ContinuousClock.Instant
    ) -> BiometricReconfirmReceiveOutcome {
        guard isPeerPaired else {
            return .refused(.refusedNotPaired)
        }
        guard isScreenUnlocked else {
            return .refused(.refusedScreenLocked)
        }
        guard prompt == nil else {
            return .refused(.refusedPending)
        }
        guard attempts.placesLeft(at: now) > 0 else {
            return .refused(.refusedRateLimited)
        }
        attempts.use(at: now)
        let shown = BiometricReconfirmPrompt(
            requestID: incoming.requestID,
            sessionID: incoming.sessionID,
            peerPublicKey: incoming.peerPublicKey,
            clientName: Self.onOneLine(incoming.clientName)
        )
        prompt = shown
        return .shown(shown)
    }

    mutating func approve(requestID: UUID) -> BiometricReconfirmPrompt? {
        takePrompt(matching: requestID)
    }

    mutating func deny(requestID: UUID) -> BiometricReconfirmPrompt? {
        takePrompt(matching: requestID)
    }

    mutating func cancel(requestID: UUID, sessionID: UUID) -> BiometricReconfirmPrompt? {
        guard let shown = prompt, shown.requestID == requestID, shown.sessionID == sessionID else {
            return nil
        }
        prompt = nil
        return shown
    }

    mutating func expire(requestID: UUID) -> BiometricReconfirmPrompt? {
        takePrompt(matching: requestID)
    }

    mutating func lockScreen() -> BiometricReconfirmPrompt? {
        defer { prompt = nil }
        return prompt
    }

    mutating func endSession(_ sessionID: UUID) -> BiometricReconfirmPrompt? {
        guard let shown = prompt, shown.sessionID == sessionID else {
            return nil
        }
        prompt = nil
        return shown
    }

    private mutating func takePrompt(matching requestID: UUID) -> BiometricReconfirmPrompt? {
        guard let shown = prompt, shown.requestID == requestID else {
            return nil
        }
        prompt = nil
        return shown
    }

    private static func onOneLine(_ name: String) -> String {
        let breaking = CharacterSet.controlCharacters.union(.newlines)
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.map { breaking.contains($0) ? " " : $0 }))
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Paired Device" : cleaned
    }
}
