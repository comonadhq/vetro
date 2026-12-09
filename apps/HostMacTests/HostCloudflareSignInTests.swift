import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("Host Cloudflare Remote Setup Sign-In", .serialized, .timeLimit(.minutes(1)))
struct HostCloudflareSignInTests {
    @Test(
        "Sign-in starts local tunnel, advertises cf:// QR, stores 0 API tokens [control:host-cf-sign-in]"
    )
    func signInProvisionsStartsLocalTunnelAdvertisesCFQRAndStoresZeroAPITokens() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "11111111-2222-3333-4444-555555555555",
            accountTag: "acct-live-1",
            secretByte: 0x42
        )
        let signInURLString =
            "https://dash.cloudflare.com/argotunnel?aud=&callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc"
        let signInURL = try #require(URL(string: signInURLString))
        let openedURLs = Mutex<[URL]>([])
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: signInURL, result: .success(provisioned)),
            openURL: { url in openedURLs.withLock { $0.append(url) } }
        )

        #expect(!controller.isHosting)
        #expect(!controller.hasSavedRemoteRoute)

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        #expect(controller.isHosting)
        #expect(openedURLs.withLock { $0 }.isEmpty)
        let expectedRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio-mac-vetro.example.com")
        #expect(controller.cloudflareState.activeRoute == expectedRoute)
        #expect(controller.hasSavedRemoteRoute)
        #expect(controller.cloudflareState.signInState == .running(
            CloudflareManagedTunnelSummary(
                tunnelID: provisioned.tunnelID,
                tunnelName: "studio-mac-vetro",
                hostname: "studio-mac-vetro.example.com",
                zoneName: "example.com",
                accessConfigured: false,
                accessCapability: provisioned.accessCapability
            )
        ))

        let savedConfig = try #require(try configStore.loadConfig())
        #expect(savedConfig.authKind == .localCredentials)
        #expect(savedConfig.tunnelID == provisioned.tunnelID)
        #expect(try configStore.loadLocalCredentials() == provisioned.credentials)
        #expect(try configStore.loadTunnelToken() == nil)
        for storedBlob in keychain.allStoredStrings {
            #expect(!storedBlob.contains("apiToken"))
        }

        let launch = try #require(runner.launches.last)
        #expect(launch.environment["TUNNEL_CRED_CONTENTS"] != nil)
        #expect(!launch.arguments.contains(provisioned.credentials.tunnelSecret))

        let offer = try await controller.beginPairing(mode: .qrCode)
        #expect(offer.advertisedRoutes.contains(expectedRoute))
        #expect(offer.qrURI.contains("cf://studio-mac-vetro.example.com"))
    }

    @Test("Applying Access policy live evicts pre-policy session, enforces JWKS, and persists config")
    func applyingAccessPolicyLiveEvictsPrePolicySessionAndRequiresValidJWT() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "signin-access-1")
        let configStore = HostCloudflareConfigStore(backend: RecordingCFKeychainBackend())
        let peerStore = InMemoryPeerStore()
        let clientKey = NoisePrivateKey()
        try await peerStore.savePeer(
            PairedPeer(
                id: "peer-1",
                name: "Alex iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 1_800_000_000
            )
        )
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "22222222-3333-4444-5555-666666666666",
            accountTag: "acct-live-2",
            secretByte: 0x51
        )
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            peerStore: peerStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            jwk: jwkFixture.jwk
        )

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let hostKey = try #require(controller.hostPublicKey)

        let prePolicyClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await prePolicyClient.close() } }
        let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: .none)
        _ = try await prePolicyClient.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey)
        try await waitUntil { controller.activeSessionID != nil }

        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = ""
        await #expect(throws: NetworkAdapterError.self) { try await controller.applyCloudflareAccessPolicy() }

        controller.cloudflareState.accessAudience = "vetro-aud"
        controller.cloudflareState.accessAllowedEmails = "owner@comonad.co.uk"
        try await controller.applyCloudflareAccessPolicy()

        try await waitUntil { controller.activeSessionID == nil }
        let savedConfig = try #require(try configStore.loadConfig())
        #expect(savedConfig.accessTeamDomain == "comonad.cloudflareaccess.com")
        #expect(savedConfig.accessAudience == "vetro-aud")
        #expect(savedConfig.accessAllowedEmails == ["owner@comonad.co.uk"])
        #expect(try configStore.loadLocalCredentials() == provisioned.credentials)

        let postPolicyClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await postPolicyClient.close() } }
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await postPolicyClient.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey)
        }
        let jwt = try jwkFixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let authEndpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: .accessJWT(jwt))
        _ = try await postPolicyClient.connect(endpoint: authEndpoint, hostPublicKey: hostKey)
        try await waitUntil { controller.activeSessionID != nil }
    }

    @Test("Cloudflare sign-out stops tunnel, clears Keychain secrets, and preserves paired peers")
    func signOutStopsTunnelClearsKeychainAndPreservesPairedPeers() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let peerStore = InMemoryPeerStore()
        let savedPeer = PairedPeer(
            id: "keep-me",
            name: "Owner iPhone",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 1_800_000_000
        )
        try await peerStore.savePeer(savedPeer)
        let creds = try CloudflareTunnelCredentials(
            accountTag: "acct-3",
            tunnelSecret: Data(repeating: 0x61, count: 32).base64EncodedString(),
            tunnelID: "33333333-4444-5555-6666-777777777777"
        )
        let provisioned = CloudflareProvisionedTunnel(
            tunnelID: creds.tunnelID,
            tunnelName: "studio-mac-vetro",
            hostname: "studio-mac-vetro.example.com",
            zoneName: "example.com",
            credentials: creds,
            accessCapability: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
        )
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            peerStore: peerStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned))
        )

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        await controller.requestCloudflareSignOut()
        let confirmation = try #require(controller.cloudflareState.signOutConfirmation)
        #expect(confirmation.pairedCount == 1)
        #expect(confirmation.hostname == "studio-mac-vetro.example.com")

        await controller.confirmCloudflareSignOut()

        #expect(controller.cloudflareState.signInState == .signedOut)
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.dualWebSocketServer == nil)
        #expect(try configStore.loadConfig() == nil)
        #expect(try configStore.loadLocalCredentials() == nil)
        #expect(!controller.hasSavedRemoteRoute)
        #expect(try await peerStore.loadPeers() == [savedPeer])
        #expect(controller.pairedPeers == [savedPeer])
    }

    @Test("Relaunch auto-restores saved locally-managed Cloudflare tunnel from Keychain")
    func relaunchAutoRestoresSavedLocalCredentialsTunnel() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let creds = try CloudflareTunnelCredentials(
            accountTag: "acct-relaunch",
            tunnelSecret: Data(repeating: 0x71, count: 32).base64EncodedString(),
            tunnelID: "44444444-5555-6666-7777-888888888888"
        )
        let config = HostCloudflareNamedConfig(
            hostname: "studio-mac-vetro.example.com",
            loopbackPort: 0,
            accessTeamDomain: "",
            accessAudience: "",
            accessAllowedEmails: [],
            tunnelID: creds.tunnelID,
            tunnelName: "studio-mac-vetro",
            zoneName: "example.com",
            authKind: .localCredentials
        )
        try configStore.save(config: config, localCredentials: creds)

        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .failure(.signInCancelled))
        )
        #expect(controller.hasSavedRemoteRoute)

        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let expectedRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio-mac-vetro.example.com")
        #expect(controller.cloudflareState.activeRoute == expectedRoute)
        if case let .running(summary) = controller.cloudflareState.signInState {
            #expect(summary.tunnelID == creds.tunnelID)
            #expect(!summary.accessConfigured)
        } else {
            Issue.record("expected restored running signInState on relaunch")
        }
    }

    @Test("Cancelling in-flight Cloudflare sign-in resets state to signedOut and renders expected views")
    func cancellingSignInResetsStateAndViewsRenderGuidance() async throws {
        let gate = HostTestPauseGate()
        let provisioner = BlockingCloudflaredSignInProvisioner(gate: gate)
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: HostCloudflareConfigStore(backend: RecordingCFKeychainBackend()),
            provisioner: provisioner
        )

        let signedOutText = try visibleText(of: VStack(spacing: 8) {
            HostCloudflareSectionView(controller: controller)
        }.frame(width: 640))
        #expect(signedOutText.contains("Sign in to Cloudflare"))

        let task = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await gate.waitUntilPaused()
        controller.cancelCloudflareSignIn()
        await gate.release()
        await task.value

        #expect(controller.cloudflareState.signInState == .signedOut)
        await controller.stopHosting()
    }
}

extension HostCloudflareSignInTests {
    @Test("Switching to Quick Tunnel clears running sign-in state and refuses applyCloudflareAccessPolicy")
    func switchingToQuickTunnelClearsRunningSignInAndBlocksAccessApply() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "s3-quick")
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://switch-fox.trycloudflare.com"])
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "55555555-6666-7777-8888-999999999999",
            accountTag: "acct-s3",
            secretByte: 0x31
        )
        let controller = try makeSignInController(
            runner: runner,
            configStore: HostCloudflareConfigStore(backend: RecordingCFKeychainBackend()),
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            jwk: jwkFixture.jwk
        )

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        let quickRoute = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        #expect(quickRoute == .cloudflareQuickTunnel(hostname: "switch-fox.trycloudflare.com"))
        #expect(controller.cloudflareState.signInState == .signedOut)

        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "vetro-aud"
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.applyCloudflareAccessPolicy()
        }
        #expect(controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.cloudflareState.activeRoute == quickRoute)
    }

    @Test("Restarting hosting enforces persisted Access policy even if editable draft fields were cleared")
    func restartHostingEnforcesPersistedAccessPolicyOverClearedDrafts() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "s4-persist")
        let configStore = HostCloudflareConfigStore(backend: RecordingCFKeychainBackend())
        let peerStore = InMemoryPeerStore()
        let clientKey = NoisePrivateKey()
        try await peerStore.savePeer(
            PairedPeer(id: "p4", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let creds = try CloudflareTunnelCredentials(
            accountTag: "acct-s4",
            tunnelSecret: Data(repeating: 0x44, count: 32).base64EncodedString(),
            tunnelID: "66666666-7777-8888-9999-aaaaaaaaaaaa"
        )
        let savedConfig = HostCloudflareNamedConfig(
            hostname: "studio-mac-vetro.example.com",
            loopbackPort: 0,
            accessTeamDomain: "comonad.cloudflareaccess.com",
            accessAudience: "vetro-aud",
            accessAllowedEmails: ["owner@comonad.co.uk"],
            tunnelID: creds.tunnelID,
            tunnelName: "studio-mac-vetro",
            zoneName: "example.com",
            authKind: .localCredentials
        )
        try configStore.save(config: savedConfig, localCredentials: creds)

        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            peerStore: peerStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .failure(.signInCancelled)),
            jwk: jwkFixture.jwk
        )
        controller.cloudflareState.accessTeamDomain = ""
        controller.cloudflareState.accessAudience = ""
        controller.cloudflareState.accessAllowedEmails = ""

        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let port = try #require(controller.cloudflareState.loopbackPort)
        let hostKey = try #require(controller.hostPublicKey)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .none)
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await client.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey)
        }
        #expect(controller.cloudflareState.accessTeamDomain == "comonad.cloudflareaccess.com")
        #expect(controller.cloudflareState.accessAudience == "vetro-aud")
    }

    @Test("Cancelling sign-in during tunnel startup aborts launch and leaves zero saved credentials or route")
    func cancellingDuringTunnelStartupLeavesNoRunningTunnelOrSavedCredentials() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let gate = HostTestPauseGate()
        let supervisor = CloudflaredSupervisor(
            binaryProvider: GatedBinaryProvider(gate: gate),
            processRunner: runner,
            clock: { 1_800_000_000 }
        )
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "77777777-8888-9999-aaaa-bbbbbbbbbbbb",
            accountTag: "acct-s5",
            secretByte: 0x55
        )
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(
                displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
            ),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            lanAddressResolver: { "192.168.1.40" },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflaredSupervisor: supervisor,
            cloudflareConfigStore: configStore,
            cloudflaredSignInProvisioner: StubCloudflaredSignInProvisioner(
                signInURL: nil,
                result: .success(provisioned)
            ),
            clock: { 1_800_000_000 }
        )

        let signInTask = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await gate.waitUntilPaused()
        controller.cancelCloudflareSignIn()
        await gate.release()
        await signInTask.value
        defer { Task { await controller.stopHosting() } }

        #expect(controller.cloudflareState.signInState == .signedOut)
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.dualWebSocketServer == nil)
        #expect(try configStore.loadLocalCredentials() == nil)
        #expect(try configStore.loadConfig() == nil)
        #expect(runner.launches.isEmpty)
    }

    @Test("Stopped or exited saved Cloudflare tunnel restarts saved credentials without re-provisioning")
    func stoppedAndExitedSavedTunnelReusesCredentialsWithoutReprovisioning() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "88888888-9999-aaaa-bbbb-cccccccccccc",
            accountTag: "acct-s6",
            secretByte: 0x66
        )
        let provisioner = StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned))
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: provisioner
        )

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }
        #expect(provisioner.callCount == 1)

        await controller.stopCloudflareTunnel()
        let stoppedText = try visibleText(of: VStack(spacing: 8) {
            HostCloudflareSectionView(controller: controller)
        }.frame(width: 640))
        #expect(stoppedText.contains("Start Tunnel"))
        #expect(stoppedText.contains("Sign Out"))
        #expect(!stoppedText.contains("Sign in to Cloudflare"))

        await controller.startSavedCloudflareTunnel(loopbackPort: 0)
        #expect(provisioner.callCount == 1)
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))

        let runningHandle = try await runner.waitForLastHandle()
        runningHandle.simulateExit(status: 1)
        try await waitUntil { controller.cloudflareState.activeRoute == nil }
        #expect(controller.cloudflareState.signInState == .failed(.tunnelStartFailed))

        await controller.startSavedCloudflareTunnel(loopbackPort: 0)
        #expect(provisioner.callCount == 1)
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))
    }

    @Test("Keychain persistence failures surface errors on Access apply and Sign Out instead of being swallowed")
    func keychainPersistenceFailuresSurfaceErrors() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "s9-kc")
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "99999999-aaaa-bbbb-cccc-dddddddddddd",
            accountTag: "acct-s9",
            secretByte: 0x79
        )
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            jwk: jwkFixture.jwk
        )

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        keychain.setFailOnWrite(true)
        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "vetro-aud"
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.applyCloudflareAccessPolicy()
        }
        #expect(controller.errorMessage(in: .tunnel) != nil)

        keychain.setFailOnWrite(false)
        keychain.setFailOnDelete(true)
        await controller.confirmCloudflareSignOut()
        #expect(controller.errorMessage(in: .tunnel) != nil)
        #expect(try configStore.loadLocalCredentials() == provisioned.credentials)
    }
}
