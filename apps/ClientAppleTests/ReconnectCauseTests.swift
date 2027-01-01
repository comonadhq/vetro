import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
@Suite("A reconnection or a quick action says why it failed")
struct ReconnectCauseTests {
    @Test("The last text of a reconnection is its cause [control:problem-reconnect]", arguments: [
        (
            NetworkAdapterError.cloudflareAccessUnauthorized("RAWMARKER"),
            "Cloudflare needs a sign-in. Sign in to open this Mac."
        ),
        (
            .noise(.authenticationFailed),
            "Another Mac answers at this address, or the two Vetro apps do not match. "
                + "Update both apps, then open Devices in Vetro on the Mac and look for this device."
        ),
        (
            .tailscalePeerDenied("RAWMARKER"),
            "This Mac allows only its own Tailscale account. Sign in to Tailscale with the account of the Mac."
        ),
        (.connectionFailed("RAWMARKER"), "The connection failed. Check the network, then try again.")
    ])
    func reconnectionNamesItsCause(error: NetworkAdapterError, text: String) async throws {
        try await expectLastText(text, endpoints: ["cf://mac.example.com"], error: error)
    }

    @Test("A Mac with no route in reach gives a step that works [control:problem-reconnect-route]", arguments: [
        (
            ["ts://studio-vetro.tail1a2b3.ts.net"],
            true,
            "The Mac did not answer in time. Make sure that it is awake and that Vetro is open there."
        ),
        (
            ["lan://192.168.1.20:47800", "ts://studio-vetro.tail1a2b3.ts.net"],
            true,
            "The Mac did not answer in time. Make sure that it is awake and that Vetro is open there."
        ),
        (
            ["lan://192.168.1.20:47800", "ts://studio-vetro.tail1a2b3.ts.net"],
            false,
            "The Mac did not answer in time. Make sure that it is awake and that Vetro is open there."
        ),
        ([], true, "This Mac has no saved address. Pair it again.")
    ])
    func missingRouteGivesAStep(endpoints: [String], hasTailscaleSignIn: Bool, text: String) async throws {
        try await expectLastText(
            text,
            endpoints: endpoints,
            error: .requestTimedOut,
            hasTailscaleSignIn: hasTailscaleSignIn
        )
    }

    @Test("Only a phone with a Tailscale sign-in blames Tailscale [control:problem-unused-tailscale]", arguments: [
        (["lan://192.168.1.20:47800", studioTailnetEndpoint], false, OSSurfacePowerError.unreachable),
        (
            ["lan://192.168.1.20:47800", studioTailnetEndpoint],
            true,
            .routeProblem(ConnectionProblem.tailscaleOutOfReach)
        ),
        ([studioTailnetEndpoint], false, .routeProblem(ConnectionProblem.tailscaleOutOfReach))
    ])
    func quickActionBlamesTailscale(
        endpoints: [String],
        hasTailscaleSignIn: Bool,
        error: OSSurfacePowerError
    ) async throws {
        let (store, mac) = try await makePhone(
            endpoints: endpoints,
            error: .requestTimedOut,
            hasTailscaleSignIn: hasTailscaleSignIn
        )
        store.shortPowerQUICSenderOverride = { _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut }

        let result = await store.handleOSSurfacePowerRequest(OSSurfacePowerRequest(
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex),
            action: .lock,
            source: .appIntent
        ))

        #expect(result == .failed(error))
    }

    private func expectLastText(
        _ text: String,
        endpoints: [String],
        error: NetworkAdapterError,
        hasTailscaleSignIn: Bool = false
    ) async throws {
        let (store, mac) = try await makePhone(
            endpoints: endpoints,
            error: error,
            hasTailscaleSignIn: hasTailscaleSignIn
        )

        store.beginAutomaticFailover(for: mac)
        await store.failoverTask?.value

        #expect(store.failoverStatus == .exhausted)
        #expect(store.endedSession?.macName == "Studio Mac")
        #expect(store.endedSession.map { String(localized: $0.end.nextStep(wake: .atTheMac)) } == text)
        #expect(store.lastErrorMessage == nil)
    }

    private func makePhone(
        endpoints: [String],
        error: NetworkAdapterError,
        hasTailscaleSignIn: Bool
    ) async throws -> (store: WorkspaceStore, mac: PairedHostRecord) {
        let keychain = InMemoryClientKeychainBackend()
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await PairedHostStore(backend: keychain).saveHost(mac)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: PowerAlwaysAvailableBiometricPort(),
                preferences: InMemoryClientPreferenceBackend(),
                initialSceneState: .active
            ),
            enableBonjour: false,
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw error },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw error },
            tailnetDialEndpoint: { _ in nil },
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: hasTailscaleSignIn),
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, sleeper: { _ in })
        )
        await store.loadPairedHosts()
        return (store, mac)
    }
}
