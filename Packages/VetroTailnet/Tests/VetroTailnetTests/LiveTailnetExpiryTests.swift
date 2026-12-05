import Foundation
@_spi(Testing) import TailnetLive
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Live tailnet key expiry", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetExpiryTests {
    @Test("An expired key reads as expired, also while its new sign-in URL waits")
    func expiredKeyWithAWaitingSignInURLReadsAsExpired() async throws {
        try await withExpiringClientNode { control, configuration in
            try await withClientTailnet(configuration, control: control, hasStoredSignIn: false) { _, tailnet in
                try await signInUntilTheKeyExpires(tailnet, configuration: configuration, control: control)
                try await tailnet.signIn(nodeName: configuration.nodeName)
                try await reached("a waiting sign-in for the expired key", of: tailnet) { state -> TailnetNodeState? in
                    guard case .awaitingLogin(_, .keyExpired) = state else {
                        return nil
                    }
                    return state
                }
            }
        }
    }

    @Test("An expired key reads as expired after a restart on the same state, where the node has no self node")
    func expiredKeyReadsAsExpiredAfterARestart() async throws {
        try await withExpiringClientNode { control, configuration in
            try await withClientTailnet(configuration, control: control, hasStoredSignIn: false) { _, tailnet in
                try await signInUntilTheKeyExpires(tailnet, configuration: configuration, control: control)
            }
            try await withClientTailnet(configuration, control: control, hasStoredSignIn: true) { driver, tailnet in
                let restarted = try await awaitStatus(of: driver) { $0.signInURL != nil }
                try await reached(.signedOut(.keyExpired), of: tailnet)

                #expect(restarted.backendState == .needsLogin)
                #expect(restarted.selfNode == nil)
            }
        }
    }
}

private let expiredKeyExpiry = Date(timeIntervalSince1970: 1_000_000_000)
private let fastPolling = TailnetStatusPolling(interval: .milliseconds(100), maxBackoff: .seconds(1))

private func withExpiringClientNode(
    _ body: (TestControl, TailnetNodeConfiguration) async throws -> Void
) async throws {
    try await withTestControl(
        requiringSignIn: true,
        keyExpiryHost: TailnetPair.clientName,
        keyExpiry: expiredKeyExpiry
    ) { control, stateRoot in
        try await body(control, nodeConfiguration(TailnetPair.clientName, stateRoot: stateRoot))
    }
}

private func signInUntilTheKeyExpires(
    _ tailnet: ClientTailnet,
    configuration: TailnetNodeConfiguration,
    control: TestControl
) async throws {
    try await tailnet.signIn(nodeName: configuration.nodeName)
    let signInURL = try await reached("a waiting first sign-in", of: tailnet) { state -> URL? in
        guard case let .awaitingLogin(url, _) = state else {
            return nil
        }
        return url
    }
    try await control.completeSignIn(signInURL)
    try await reached(.signedOut(.keyExpired), of: tailnet)
}

private func withClientTailnet(
    _ configuration: TailnetNodeConfiguration,
    control: TestControl,
    hasStoredSignIn: Bool,
    body: (LiveTailnetNodeDriver, ClientTailnet) async throws -> Void
) async throws {
    let driver = LiveTailnetNodeDriver(controlURL: control.url)
    let tailnet = ClientTailnet(driver: driver, configuration: configuration, polling: fastPolling)
    var failure: (any Error)?
    do {
        try await tailnet.apply(
            tier: .personal,
            presence: .foreground,
            remoteAccessOn: true,
            hasStoredSignIn: hasStoredSignIn
        )
        try await body(driver, tailnet)
    } catch {
        failure = error
    }
    try await tailnet.apply(tier: .personal, presence: .background, remoteAccessOn: true, hasStoredSignIn: true)
    if let failure {
        throw failure
    }
}

private func reached(_ wanted: TailnetNodeState, of tailnet: ClientTailnet) async throws {
    _ = try await reached("\(wanted)", of: tailnet) { $0 == wanted ? $0 : nil }
}

@discardableResult
private func reached<Value>(
    _ wanted: String,
    of tailnet: ClientTailnet,
    _ match: (TailnetNodeState) -> Value?
) async throws -> Value {
    let deadline = ContinuousClock.now + .seconds(30)
    while true {
        var states = await tailnet.stateUpdates().makeAsyncIterator()
        let state = await states.next()
        if let state, let value = match(state) {
            return value
        }
        guard ContinuousClock.now < deadline else {
            let last = state.map { "\($0)" } ?? "none"
            throw TestControlFailure(description: "the Client node never reached \(wanted). The last state was \(last)")
        }
        try await Task.sleep(for: .milliseconds(50))
    }
}
