import CryptoNoise
import Foundation

public typealias NearbyMacUpdates = @Sendable () -> AsyncStream<[DiscoveredLocalHost]>

private enum NearbyEvent: Sendable {
    case seen([DiscoveredLocalHost])
    case searchEnded
    case answered(DiscoveredLocalHost)
    case noAnswer
    case timeIsOver
}

struct NearbyMacs<Reply: Sendable>: Sendable {
    typealias Question = @Sendable (ShortRequestAttempt, DiscoveredLocalHost) async throws(NetworkAdapterError) -> Void
    typealias Sender = @Sendable (ShortRequestAttempt, DiscoveredLocalHost) async throws(NetworkAdapterError) -> Reply

    let updates: NearbyMacUpdates
    let ask: Question
    let send: Sender

    func firstAnswer(to attempt: ShortRequestAttempt) async -> DiscoveredLocalHost? {
        let fingerprint = String(attempt.hostPublicKey.hexString.prefix(16))
        let deadline = ContinuousClock.now + .seconds(attempt.timeoutSeconds)
        let (events, inbox) = AsyncStream<NearbyEvent>.makeStream()
        return await withTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                for await macs in updates() {
                    inbox.yield(.seen(macs))
                }
                inbox.yield(.searchEnded)
            }
            group.addTask {
                try? await Task.sleep(until: deadline)
                inbox.yield(.timeIsOver)
            }
            var asked: Set<DiscoveredLocalHost> = []
            var openQuestions = 0
            var isSearching = true
            for await event in events {
                switch event {
                case let .seen(macs):
                    for mac in macs where mac.hostPublicKeyFingerprint == fingerprint && asked.count < mostQuestions {
                        guard asked.insert(mac).inserted else {
                            continue
                        }
                        openQuestions += 1
                        group.addTask {
                            let isMac = await provesTheKey(mac, to: attempt, until: deadline)
                            inbox.yield(isMac ? .answered(mac) : .noAnswer)
                        }
                    }
                case .searchEnded: isSearching = false
                case let .answered(mac): return mac
                case .noAnswer: openQuestions -= 1
                case .timeIsOver: return nil
                }
                if !isSearching, openQuestions == 0 {
                    return nil
                }
            }
            return nil
        }
    }

    private var mostQuestions: Int {
        8
    }

    private func provesTheKey(
        _ mac: DiscoveredLocalHost,
        to attempt: ShortRequestAttempt,
        until deadline: ContinuousClock.Instant
    ) async -> Bool {
        let rest = ShortRequestAttempt(
            hostPublicKey: attempt.hostPublicKey,
            timeoutSeconds: (deadline - .now) / .seconds(1),
            canSendFrame: attempt.canSendFrame
        )
        do throws(NetworkAdapterError) {
            try await ask(rest, mac)
            return true
        } catch {
            return ConnectionCheckEngine.status(of: error.heard(over: mac.route)).isAnswerOfTheMac
        }
    }
}

extension NearbyMacs {
    static func question(clientStaticKey: NoisePrivateKey) -> Question {
        { attempt, mac throws(NetworkAdapterError) in
            _ = try await ClientQuicTransport(clientStaticKey: clientStaticKey).probe(
                endpoint: mac.endpoint,
                hostPublicKey: attempt.hostPublicKey,
                timeoutSeconds: attempt.timeoutSeconds
            )
        }
    }
}
