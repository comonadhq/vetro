import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroClient

@MainActor
@Suite("Client Cloudflare Keychain Cleanup on Host Removal", .serialized, .timeLimit(.minutes(1)))
struct ClientCloudflareKeychainCleanupTests {
    @Test(
        "Removing a Host clears saved Cloudflare JWT and Service Token [control:client-cf-remove-host-clears-auth]"
    )
    func removingPairedHostClearsSavedJWTAndServiceToken() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let (store, hostStore) = makeStore(keychain: keychain)

        let jwtHost = makeHost("Studio Mac", hex: "1", endpoints: ["cf://studio.example.com"])
        try await hostStore.saveHost(jwtHost)
        await store.loadPairedHosts()
        try await store.saveCloudflareAccessJWT("header.payload.signature", forHostname: "studio.example.com")
        #expect(await store.cloudflareAuth(forHostname: "studio.example.com") == .accessJWT("header.payload.signature"))

        await store.removeHost(jwtHost)

        #expect(store.pairedHosts.isEmpty)
        #expect(await store.cloudflareAuth(forHostname: "studio.example.com") == .none)
        #expect(await store.storedCloudflareCredential(forHostname: "studio.example.com") == nil)
        #expect(try readCloudflareBlob(from: keychain) == nil)

        let tokenHost = makeHost("Office Mac", hex: "2", endpoints: ["cf://office.example.com"])
        try await hostStore.saveHost(tokenHost)
        await store.loadPairedHosts()
        try await store.saveCloudflareServiceToken(
            clientID: "cid-office",
            clientSecret: "csec-office",
            forHostname: " Office.Example.COM "
        )
        #expect(
            await store.cloudflareAuth(forHostname: "office.example.com")
                == .serviceToken(clientID: "cid-office", clientSecret: "csec-office")
        )

        await store.removeHost(tokenHost)

        #expect(store.pairedHosts.isEmpty)
        #expect(await store.cloudflareAuth(forHostname: "office.example.com") == .none)
        #expect(await store.storedCloudflareCredential(forHostname: "office.example.com") == nil)
        #expect(try readCloudflareBlob(from: keychain) == nil)
    }

    @Test("Shared hostname auth stays until the last Host is removed [control:client-cf-shared-hostname-preserved]")
    func sharedHostnameCredentialPersistsUntilLastHostRemoved() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let (store, hostStore) = makeStore(keychain: keychain)

        let firstHost = makeHost("Studio Mac", hex: "a", endpoints: ["cf://shared.example.com"])
        let secondHost = makeHost(
            "Mac mini",
            hex: "b",
            endpoints: ["lan://192.168.1.20:47800", "cf://SHARED.example.com"]
        )
        let unrelatedHost = makeHost("Office Mac", hex: "c", endpoints: ["cf://other.example.com"])
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        try await hostStore.saveHost(unrelatedHost)
        await store.loadPairedHosts()

        try await store.saveCloudflareServiceToken(
            clientID: "cid-shared",
            clientSecret: "csec-shared",
            forHostname: "shared.example.com"
        )
        try await store.saveCloudflareAccessJWT("jwt-other", forHostname: "other.example.com")
        keychain.clearLog()

        await store.removeHost(firstHost)

        #expect(
            await store.cloudflareAuth(forHostname: "shared.example.com")
                == .serviceToken(clientID: "cid-shared", clientSecret: "csec-shared")
        )
        #expect(await store.cloudflareAuth(forHostname: "other.example.com") == .accessJWT("jwt-other"))
        #expect(keychain.cloudflareMutations().isEmpty)

        await store.removeHost(secondHost)

        #expect(await store.cloudflareAuth(forHostname: "shared.example.com") == .none)
        #expect(await store.storedCloudflareCredential(forHostname: "shared.example.com") == nil)
        #expect(await store.cloudflareAuth(forHostname: "other.example.com") == .accessJWT("jwt-other"))
        #expect(keychain.cloudflareMutations() == [.write])

        keychain.clearLog()
        await store.removeHost(unrelatedHost)

        #expect(await store.cloudflareAuth(forHostname: "other.example.com") == .none)
        #expect(keychain.cloudflareMutations() == [.delete])
        #expect(try readCloudflareBlob(from: keychain) == nil)
    }

    @Test("Removing a Host clears persisted named routes [control:client-cf-multi-route-and-stale-record]")
    func staleRecordRemovalClearsPersistedOrphanedNamedRoutesAndIgnoresQuickTunnels() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let (store, hostStore) = makeStore(keychain: keychain)

        let persistedMultiRoute = makeHost(
            "Studio Mac",
            hex: "d",
            endpoints: [
                "lan://192.168.1.10:47800",
                "cf://primary.example.com",
                "cf://secondary.example.com",
                "cf://shared.example.com",
                "cfq://amber-fox.trycloudflare.com"
            ]
        )
        let sharingHost = makeHost("MacBook Air", hex: "e", endpoints: ["cf://shared.example.com"])
        try await hostStore.saveHost(persistedMultiRoute)
        try await hostStore.saveHost(sharingHost)
        await store.loadPairedHosts()

        try await store.saveCloudflareAccessJWT("jwt-primary", forHostname: "primary.example.com")
        try await store.saveCloudflareAccessJWT("jwt-secondary", forHostname: "secondary.example.com")
        try await store.saveCloudflareAccessJWT("jwt-shared", forHostname: "shared.example.com")
        try await store.saveCloudflareAccessJWT("jwt-quick", forHostname: "amber-fox.trycloudflare.com")
        keychain.clearLog()

        let staleUIRecord = makeHost("Studio Mac", hex: "d", endpoints: ["lan://192.168.1.10:47800"])
        await store.removeHost(staleUIRecord)

        #expect(await store.cloudflareAuth(forHostname: "primary.example.com") == .none)
        #expect(await store.cloudflareAuth(forHostname: "secondary.example.com") == .none)
        #expect(await store.cloudflareAuth(forHostname: "shared.example.com") == .accessJWT("jwt-shared"))
        #expect(
            await store.cloudflareAuth(forHostname: "amber-fox.trycloudflare.com") == .accessJWT("jwt-quick")
        )
        #expect(keychain.cloudflareMutations() == [.write])
    }

    @Test("Failed auth or host delete keeps state recoverable [control:client-cf-remove-failure-preserves-auth]")
    func removalFailureBoundariesKeepStateRecoverableOnRetry() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let (store, hostStore) = makeStore(keychain: keychain)
        let host = makeHost("Studio Mac", hex: "4", endpoints: ["cf://fault.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.saveCloudflareServiceToken(
            clientID: "cid-fault",
            clientSecret: "csec-fault",
            forHostname: "fault.example.com"
        )
        keychain.clearLog()

        keychain.failDeletes(forService: CloudflareAuthStore.defaultService)
        await store.removeHost(host)

        #expect(store.pairedHosts.count == 1)
        #expect(try await hostStore.loadHosts().count == 1)
        #expect(store.lastErrorMessage.map { String(localized: $0) } == "Could not clear saved credentials.")
        #expect(
            await store.cloudflareAuth(forHostname: "fault.example.com")
                == .serviceToken(clientID: "cid-fault", clientSecret: "csec-fault")
        )
        #expect(keychain.orderedMutations().isEmpty)

        keychain.clearFaults()
        keychain.clearLog()
        await store.removeHost(host)

        #expect(store.pairedHosts.isEmpty)
        #expect(store.lastErrorMessage == nil)
        #expect(await store.cloudflareAuth(forHostname: "fault.example.com") == .none)
        #expect(keychain.orderedMutations() == [
            KeychainEvent(kind: .delete, service: CloudflareAuthStore.defaultService),
            KeychainEvent(kind: .delete, service: PairedHostStore.defaultService)
        ])

        try await store.saveCloudflareAccessJWT("staged-for-new-pair", forHostname: "fault.example.com")
        keychain.clearLog()
        await store.removeHost(host)
        #expect(await store.cloudflareAuth(forHostname: "fault.example.com") == .accessJWT("staged-for-new-pair"))
        #expect(keychain.cloudflareMutations().isEmpty)
    }

    @Test("Failed host delete retries cleanly and browser sign-in during Host removal never orphans a JWT")
    func failedHostDeleteAndSignInRaceStayConsistent() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let signInGate = GatedWebSignInProvider(jwt: "late-browser-jwt")
        let (store, hostStore) = makeStore(keychain: keychain, webSignIn: signInGate)

        let host = makeHost("Office Mac", hex: "5", endpoints: ["cf://host-err.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.saveCloudflareAccessJWT("jwt-host-err", forHostname: "host-err.example.com")
        keychain.failDeletes(forService: PairedHostStore.defaultService)
        await store.removeHost(host)
        #expect(store.pairedHosts.count == 1)
        #expect(await store.cloudflareAuth(forHostname: "host-err.example.com") == .none)
        #expect(store.lastErrorMessage != nil)

        keychain.clearFaults()
        keychain.clearLog()
        await store.removeHost(host)
        #expect(store.pairedHosts.isEmpty)
        #expect(store.lastErrorMessage == nil)
        #expect(keychain.cloudflareMutations().isEmpty)

        let raceHost = makeHost("Race Mac", hex: "a", endpoints: ["cf://race.example.com"])
        try await hostStore.saveHost(raceHost)
        await store.loadPairedHosts()
        let signInTask = Task<Result<String, CloudflareWebSignInError>, Never> { @MainActor in
            do throws(CloudflareWebSignInError) {
                let jwt = try await store.signInToCloudflareAccessWeb(hostname: "race.example.com")
                return .success(jwt)
            } catch {
                return .failure(error)
            }
        }
        await signInGate.waitUntilStarted()
        await store.removeHost(raceHost)
        await signInGate.release()

        #expect(await signInTask.value == .failure(.cancelled))
        #expect(await store.cloudflareAuth(forHostname: "race.example.com") == .none)
        #expect(try readCloudflareBlob(from: keychain) == nil)
    }

    @Test(
        "Removal Keychain steps obey monad identity and associativity laws [control:client-cf-cleanup-laws]",
        arguments: [false, true]
    )
    func removalStepsObeyMonadIdentityAndAssociativityLaws(failClear: Bool) async throws {
        let hostA = makeHost("Mac A", hex: "7", endpoints: ["cf://only-a.example.com", "cf://shared-law.example.com"])
        let hostB = makeHost("Mac B", hex: "8", endpoints: ["cf://only-b.example.com", "cf://shared-law.example.com"])

        for order in CompositionOrder.allCases {
            let keychain = RecordingFaultKeychainBackend()
            let hostStore = PairedHostStore(backend: keychain)
            let authStore = CloudflareAuthStore(backend: keychain)
            try await hostStore.saveHost(hostA)
            try await hostStore.saveHost(hostB)
            try await authStore.saveAccessJWT("jwt-a", forHostname: "only-a.example.com")
            try await authStore.saveAccessJWT("jwt-b", forHostname: "only-b.example.com")
            try await authStore.saveAccessJWT("jwt-shared", forHostname: "shared-law.example.com")
            keychain.clearLog()
            if failClear {
                keychain.failWrites(forService: CloudflareAuthStore.defaultService)
            }

            let loadStep: KeychainStep<String, [String]> = { publicKeyHex in
                let hosts = try await hostStore.loadHosts()
                return CloudflareAuthStore.orphanedHostnames(removingHostPublicKeyHex: publicKeyHex, from: hosts)
            }
            let clearStep: KeychainStep<[String], [String]> = { orphaned in
                try await authStore.clearAuth(forHostnames: orphaned)
                return orphaned
            }
            let deleteStep: KeychainStep<[String], [PairedHostRecord]> = { _ in
                try await hostStore.removeHost(publicKeyHex: hostA.publicKeyHex)
                return try await hostStore.loadHosts()
            }
            let idIn: KeychainStep<String, String> = { $0 }
            let idOut: KeychainStep<[PairedHostRecord], [PairedHostRecord]> = { $0 }

            let left = then(then(loadStep, clearStep), deleteStep)
            let run: KeychainStep<String, [PairedHostRecord]> = switch order {
            case .left: left
            case .right: then(loadStep, then(clearStep, deleteStep))
            case .leftIdentity: then(idIn, left)
            case .rightIdentity: then(left, idOut)
            }

            if failClear {
                let expected = ClientKeychainError.writeFailed(
                    "simulated keychain write failure for \(CloudflareAuthStore.defaultService)"
                )
                await #expect(throws: expected) { _ = try await run(hostA.publicKeyHex) }
                #expect(try await hostStore.loadHosts().map(\.publicKeyHex) == [hostA.publicKeyHex, hostB.publicKeyHex])
                #expect(await authStore.auth(forHostname: "only-a.example.com") == .accessJWT("jwt-a"))
                #expect(keychain.orderedMutations().isEmpty)
            } else {
                #expect(try await run(hostA.publicKeyHex).map(\.publicKeyHex) == [hostB.publicKeyHex])
                #expect(await authStore.auth(forHostname: "only-a.example.com") == .none)
                #expect(await authStore.auth(forHostname: "shared-law.example.com") == .accessJWT("jwt-shared"))
                #expect(await authStore.auth(forHostname: "only-b.example.com") == .accessJWT("jwt-b"))
                #expect(keychain.orderedMutations() == [
                    KeychainEvent(kind: .write, service: CloudflareAuthStore.defaultService),
                    KeychainEvent(kind: .write, service: PairedHostStore.defaultService)
                ])
            }
        }
    }
}

extension ClientCloudflareKeychainCleanupTests {
    @Test("Queued credential saves during Host removal fail without recreating orphaned auth")
    func queuedCredentialSavesDuringRemovalRejectOrphanedAuth() async throws {
        let keychain = RecordingFaultKeychainBackend()
        let (store, hostStore) = makeStore(keychain: keychain)
        let host = makeHost("Queued Mac", hex: "c", endpoints: ["cf://queued.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.saveCloudflareAccessJWT("initial-jwt", forHostname: "queued.example.com")

        let queueGate = LifecycleGate()
        let baseGeneration = store.hostKeychainGeneration
        let holdTask = Task { @MainActor in
            await store.enqueueHostKeychainOperation { await queueGate.enterAndWait() }
        }
        defer { Task { await queueGate.release() } }
        await queueGate.waitUntilEntered()

        let removeTask = Task { @MainActor in await store.removeHost(host) }
        try await waitForGeneration(baseGeneration + 2, on: store)
        let jwtTask = enqueueSaveError { () async throws(ClientKeychainError) in
            try await store.saveCloudflareAccessJWT("stale-jwt", forHostname: "queued.example.com")
        }
        try await waitForGeneration(baseGeneration + 3, on: store)
        let tokenTask = enqueueSaveError { () async throws(ClientKeychainError) in
            try await store.saveCloudflareServiceToken(
                clientID: "cid-stale",
                clientSecret: "csec-stale",
                forHostname: "queued.example.com"
            )
        }
        try await waitForGeneration(baseGeneration + 4, on: store)

        await queueGate.release()
        await holdTask.value
        await removeTask.value

        let expected = ClientKeychainError.writeFailed(
            "Paired Mac was removed before saving Cloudflare Access credentials."
        )
        #expect(await jwtTask.value == expected)
        #expect(await tokenTask.value == expected)
        #expect(await store.cloudflareAuth(forHostname: "queued.example.com") == .none)
        #expect(try readCloudflareBlob(from: keychain) == nil)
    }

    private func waitForGeneration(_ target: UInt64, on store: WorkspaceStore) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while store.hostKeychainGeneration < target {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                throw ClientKeychainError.writeFailed("Timed out waiting for Keychain queue generation \(target)")
            }
            await Task.yield()
        }
    }

    private func enqueueSaveError(
        _ operation: @escaping @MainActor () async throws(ClientKeychainError) -> Void
    ) -> Task<ClientKeychainError?, Never> {
        Task { @MainActor in
            do throws(ClientKeychainError) {
                try await operation()
                return nil
            } catch {
                return error
            }
        }
    }
}

private typealias KeychainStep<Input, Output> = @MainActor (Input) async throws(ClientKeychainError) -> Output

private enum CompositionOrder: CaseIterable { case left, right, leftIdentity, rightIdentity }

private func then<A, B, C>(
    _ first: @escaping KeychainStep<A, B>,
    _ second: @escaping KeychainStep<B, C>
) -> KeychainStep<A, C> {
    { input async throws(ClientKeychainError) in
        try await second(first(input))
    }
}

private extension ClientCloudflareKeychainCleanupTests {
    func readCloudflareBlob(from keychain: RecordingFaultKeychainBackend) throws -> Data? {
        try keychain.readData(
            service: CloudflareAuthStore.defaultService,
            account: CloudflareAuthStore.defaultAccount
        )
    }

    func makeStore(
        keychain: RecordingFaultKeychainBackend,
        webSignIn: any CloudflareAccessWebSignInProviding = SystemCloudflareWebSignIn()
    ) -> (WorkspaceStore, PairedHostStore) {
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            cloudflareWebSignIn: webSignIn,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        return (store, hostStore)
    }

    func makeHost(_ name: String, hex: String, endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: hex, count: 64),
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }
}

private actor GatedWebSignInProvider: CloudflareAccessWebSignInProviding {
    private let jwt: String
    private var started = false
    private var released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(jwt: String) { self.jwt = jwt }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }

    func signIn(hostname _: String, callbackScheme _: String) async throws(CloudflareWebSignInError) -> String {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
        return jwt
    }
}

private enum KeychainMutationKind: Equatable, Sendable { case write, delete }

private struct KeychainEvent: Equatable, Sendable {
    let kind: KeychainMutationKind
    let service: String
}

private final class RecordingFaultKeychainBackend: ClientKeychainBackend, Sendable {
    private struct State {
        var events: [KeychainEvent] = []
        var failingWriteServices: Set<String> = []
        var failingDeleteServices: Set<String> = []
    }

    private let inner = InMemoryClientKeychainBackend()
    private let state = Mutex(State())

    func clearLog() { state.withLock { $0.events.removeAll() } }
    func failWrites(forService service: String) { state.withLock { _ = $0.failingWriteServices.insert(service) } }
    func failDeletes(forService service: String) { state.withLock { _ = $0.failingDeleteServices.insert(service) } }
    func clearFaults() {
        state.withLock {
            $0.failingWriteServices.removeAll()
            $0.failingDeleteServices.removeAll()
        }
    }

    func cloudflareMutations() -> [KeychainMutationKind] {
        state.withLock { $0.events.filter { $0.service == CloudflareAuthStore.defaultService }.map(\.kind) }
    }

    func orderedMutations() -> [KeychainEvent] { state.withLock { $0.events } }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        try inner.readData(service: service, account: account)
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        if state.withLock({ $0.failingWriteServices.contains(service) }) {
            throw .writeFailed("simulated keychain write failure for \(service)")
        }
        try inner.writeData(data, service: service, account: account)
        state.withLock { $0.events.append(KeychainEvent(kind: .write, service: service)) }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        if state.withLock({ $0.failingDeleteServices.contains(service) }) {
            throw .deleteFailed("simulated keychain delete failure for \(service)")
        }
        try inner.deleteData(service: service, account: account)
        state.withLock { $0.events.append(KeychainEvent(kind: .delete, service: service)) }
    }
}
