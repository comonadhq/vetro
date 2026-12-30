import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("An alert opens the Mac that needs an answer", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientAlertTests {
    @Test("Only a paired alert appears once, and only a tap connects")
    func alertArrival() async throws {
        let phone = try await AlertPhone.make()
        phone.store.alerts = ClientAlerts(
            receiver: FixedReceiver(permission: .allowed),
            preferences: InMemoryClientPreferenceBackend()
        )
        let alert = try phone.alert(from: phone.mac, endsAt: UInt64(Date.now.timeIntervalSince1970) + 60)
        #expect(await !phone.store.receiveAlert(alert, date: .now, tapped: false))
        await phone.store.setAlerts(true)
        #expect(await !phone.store.receiveAlert(Data(count: 53), date: .now, tapped: false))
        #expect(phone.store.history.entries.isEmpty)
        #expect(await phone.store.receiveAlert(alert, date: .now, tapped: false))
        #expect(await !phone.store.receiveAlert(alert, date: .now, tapped: false))
        #expect(phone.store.history.entries.map(\.event) == [.alert])
        #expect(!phone.store.connectionState.isConnected)
        _ = await phone.store.receiveAlert(alert, date: .now, tapped: true)
        try await waitForClientCondition { phone.store.connectionState.isConnected }
        #expect(phone.store.history.entries.filter { $0.event == .alert }.count == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    private static let now: UInt64 = 1_900_000_000

    @Test("A tap on an alert connects to its Mac and to no other [control:client-alert-open]")
    func alertConnectsToItsMac() async throws {
        let phone = try await AlertPhone.make()
        let other = NoisePrivateKey()

        try await phone.store.openAlert(phone.alert(from: other, endsAt: Self.now + 9), atUnixSeconds: Self.now)
        await phone.store.openAlert(Data(count: 53), atUnixSeconds: Self.now)
        #expect(phone.store.lastErrorMessage == nil)
        #expect(!phone.store.connectionState.isConnected)

        try await phone.store.openAlert(phone.alert(from: phone.mac, endsAt: Self.now - 301), atUnixSeconds: Self.now)
        #expect(phone.store.lastErrorMessage?.key == "The request of %@ is over.")
        #expect(!phone.store.connectionState.isConnected)

        try await phone.store.openAlert(phone.alert(from: phone.mac, endsAt: Self.now - 60), atUnixSeconds: Self.now)
        try await waitForClientCondition { phone.store.connectionState.isConnected }
        #expect(phone.store.activeConnectedHostPublicKeyHex == phone.mac.publicKey.hexString)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A tap on an alert waits for the end of App Lock and then connects [control:client-alert-lock]")
    func tapWaitsForTheUnlock() async throws {
        let phone = try await AlertPhone.make()
        #expect(phone.store.faceIDLockController.enableLock())
        await phone.store.handleScenePhaseChange(.background)
        await phone.store.handleScenePhaseChange(.active)
        try #require(phone.store.faceIDLockController.isLocked)

        try await phone.store.openAlert(phone.alert(from: phone.mac, endsAt: Self.now + 9), atUnixSeconds: Self.now)
        #expect(!phone.store.connectionState.isConnected)
        #expect(phone.store.lastErrorMessage == nil)

        _ = await phone.store.unlockWithFaceID()
        try await waitForClientCondition { phone.store.connectionState.isConnected }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "When the Mac sends no request after the tap, the Mac picture says that it is over [control:client-alert-over]"
    )
    func lateTapSaysThatItIsOver() async throws {
        for hasRequest in [false, true] {
            let phone = try await AlertPhone.make()
            phone.store.alerts.timeToArrive = .milliseconds(200)
            let alert = try phone.alert(from: phone.mac, endsAt: Self.now + 9)
            try await phone.store.connect(to: #require(phone.store.pairedHosts.first))
            try await waitForClientCondition { phone.store.connectionState.isConnected }

            await phone.store.openAlert(alert, atUnixSeconds: Self.now)
            if hasRequest {
                try phone.store.applyApprovalControl(.approvalRequest(.sample()))
                try await Task.sleep(for: .milliseconds(400))
                #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
            } else {
                try await waitForClientCondition { phone.store.displayFocusState.surfaceNoticeBanner != nil }
                #expect(phone.store.displayFocusState.surfaceNoticeBanner?.key == "The request of %@ is over.")
            }
            #expect(phone.store.lastErrorMessage == nil)
            await phone.store.disconnect(reason: "test complete")
        }
    }

    @Test("A tap that did not connect says nothing in a later Session [control:client-alert-forgotten]")
    func oldTapSaysNothing() async throws {
        let phone = try await AlertPhone.make()
        phone.store.alerts.timeToArrive = .zero
        let mac = try #require(phone.store.pairedHosts.first)
        phone.store.alerts.awaited = (mac, ApprovalAlert(id: UUID(), endsAtUnixSeconds: 0))
        try await phone.store.connect(to: mac)
        try await waitForClientCondition { phone.store.alerts.awaited == nil }

        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A slow alert service delays no connection, and the last tap on the switch wins [control:client-alert-slow]")
    func slowServiceDelaysNothing() async throws {
        for isOnAtTheEnd in [false, true] {
            let phone = try await AlertPhone.make()
            let preferences = InMemoryClientPreferenceBackend()
            preferences.set(true, forKey: "uk.co.comonad.vetro.client.approvalAlerts")
            let receiver = StuckReceiver()
            phone.store.alerts = ClientAlerts(receiver: receiver, preferences: preferences)
            let mac = try #require(phone.store.pairedHosts.first)

            let connecting = Task { try await phone.store.connect(to: mac) }
            try await waitForClientCondition { phone.store.connectionState.isConnected }
            try await waitForClientCondition { await receiver.calls == 1 }
            let switching = Task { await phone.store.setAlerts(isOnAtTheEnd) }
            try await waitForClientCondition { phone.store.alerts.generation == 2 }
            await receiver.release()
            _ = try await connecting.value
            await switching.value
            try await waitForClientCondition { await receiver.offCount == (isOnAtTheEnd ? 0 : 2) }
            #expect(phone.store.alerts.isOn == isOnAtTheEnd)
            await phone.store.disconnect(reason: "test complete")
        }
    }

    @Test("Forgetting a Mac during first-time alert setup removes its pending subscription")
    func forgetDuringSetup() async throws {
        let phone = try await AlertPhone.make()
        let receiver = StuckReceiver()
        phone.store.alerts.receiver = receiver
        let mac = try #require(phone.store.pairedHosts.first)
        let enabling = Task { await phone.store.setAlerts(true) }
        try await waitForClientCondition { await receiver.calls == 1 }
        await phone.store.removeHost(mac)
        await receiver.release()
        await enabling.value
        #expect(phone.store.pairedHosts.isEmpty)
        #expect(phone.store.alerts.addresses.isEmpty)
        #expect(await receiver.calls == 2)
    }

    @Test("The switch keeps its position, and a new Mac gets alerts too [control:client-alert-kept]")
    func switchKeepsItsPosition() async throws {
        let phone = try await AlertPhone.make()
        let preferences = InMemoryClientPreferenceBackend()
        let receiver = FixedReceiver(permission: .allowed)
        phone.store.alerts = ClientAlerts(receiver: receiver, preferences: preferences)
        await phone.store.setAlerts(true)
        #expect(await receiver.addresses.count == 1)
        #expect(ClientAlerts(preferences: preferences).isOn)

        try await phone.store.hostStore.saveHost(PairedHostRecord(
            hostName: "Book",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        ))
        await phone.store.loadPairedHosts()
        try await waitForClientCondition { await receiver.addresses.count == 2 }
    }

    @Test("A build with no alerts has no row, no search result and no text for them [control:client-alert-no-row]")
    func buildWithNoAlertsSaysNothing() async throws {
        let phone = try await AlertPhone.make()
        for (route, isShown) in [(AlertRoute.notInThisBuild, false), (.ready, true), (.noAccount, true)] {
            phone.store.alerts.receiver = FixedReceiver(permission: .allowed, route: route)
            for query in ["Alerts From Your Macs", "Notifications", "alert"] {
                let found = FunctionResults(
                    query: query,
                    macs: phone.store.pairedHosts,
                    facts: phone.store.functionFacts
                )
                #expect(found.all.contains { $0.function == .macAlerts } == isShown, "\(query) \(route)")
            }
            let text = try await recognizeRenderedLines(
                in: SecuritySettingsView(store: phone.store), size: CGSize(width: 402, height: 874), style: .light
            ).map(\.text).joined(separator: " ")
            #expect(text.contains("App Lock"), "\(text)")
            #expect(text.localizedStandardContains("alert") == isShown, "\(route) \(text)")
        }
        #expect(NoAlertReceiver().route == .notInThisBuild)
        #expect(FunctionBlock.noCloudAccount.text.contains("Sign in with the Apple Account of the Mac."))
    }

    @Test("The switch says why alerts do not work, and it keeps the answer of iOS [control:client-alert-switch]")
    func switchSaysWhy() async throws {
        let phone = try await AlertPhone.make()
        phone.store.alerts.receiver = FixedReceiver(permission: .denied, route: .noAccount)
        #expect(phone.store.block(of: .macAlerts) == .noCloudAccount)

        let receiver = FixedReceiver(permission: .allowed)
        phone.store.alerts.receiver = receiver
        #expect(phone.store.block(of: .macAlerts) == nil)
        await phone.store.setAlerts(true)
        #expect(phone.store.alerts.isOn)
        let address = try ApprovalAlertSeal(host: phone.mac, client: phone.identity.publicKey).address
        #expect(await receiver.addresses == [address])
        await phone.store.setAlerts(false)
        #expect(!phone.store.alerts.isOn)
        #expect(await receiver.addresses.isEmpty)

        phone.store.alerts.receiver = FixedReceiver(permission: .denied)
        await phone.store.setAlerts(true)
        #expect(!phone.store.alerts.isOn)
        #expect(phone.store.alerts.isDenied)
        #expect(phone.store.block(of: .macAlerts) == nil)
    }
}

private actor FixedReceiver: ApprovalAlertReceiving {
    nonisolated let route: AlertRoute
    private(set) var addresses: [Data] = []
    private let permission: AlertPermission

    init(permission: AlertPermission, route: AlertRoute = .ready) {
        self.permission = permission
        self.route = route
    }

    func turnOn(addresses: [Data]) async -> AlertPermission {
        self.addresses = addresses
        return permission
    }

    func turnOff() async {
        addresses = []
    }
}

private actor StuckReceiver: ApprovalAlertReceiving {
    nonisolated let route = AlertRoute.ready
    private(set) var calls = 0
    private(set) var offCount = 0
    private var isStuck = true
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func turnOn(addresses _: [Data]) async -> AlertPermission {
        calls += 1
        if isStuck {
            await withCheckedContinuation { waiting.append($0) }
        }
        return .allowed
    }

    func turnOff() async {
        offCount += 1
    }

    func release() {
        isStuck = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
private struct AlertPhone {
    let store: WorkspaceStore
    let mac: NoisePrivateKey
    let identity: NoisePrivateKey

    static func make(keychain: SwitchableKeychainBackend = SwitchableKeychainBackend()) async throws -> Self {
        let mac = NoisePrivateKey()
        let identities = ClientIdentityStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: identities,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: AvailableBiometricAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            enableBonjour: false,
            transportFactory: { _ in GatedOrderTransport(pauseFirstInput: false) }
        )
        try await store.hostStore.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: mac.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        ))
        store.alerts = ClientAlerts(preferences: InMemoryClientPreferenceBackend())
        await store.loadPairedHosts()
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        return try Self(store: store, mac: mac, identity: identities.loadOrCreateStaticKey().key)
    }

    func alert(from sender: NoisePrivateKey, endsAt: UInt64) throws -> Data {
        let seal = try ApprovalAlertSeal(host: sender, client: identity.publicKey)
        return try #require(seal.seal(ApprovalAlert(id: UUID(), endsAtUnixSeconds: endsAt))).sealed
    }
}

extension ClientAlertTests {
    @Test("A local Mac prompt gives one private notice that clears without an approval")
    func promptNotice() async throws {
        let phone = try await AlertPhone.make()
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        var shown: [Bool] = []
        store.sessionNotice = SessionNotice { shown.append($0) }
        try await store.connect(to: #require(store.pairedHosts.first))
        try await waitForClientCondition { store.connectionState.isConnected }
        defer { Task { await store.disconnect(reason: "finished") } }
        await store.setAlerts(true)
        store.isSceneActive = false
        store.handleIncomingMacPrompt(.question)
        #expect(store.sessionQuestion == nil)
        store.handleIncomingMacPrompt(.permission)
        try await waitForClientCondition { shown == [true] }
        store.handleIncomingMacPrompt(.password)
        store.handleIncomingInputBlock(.passwordField)
        store.handleIncomingMacPrompt(nil)
        #expect(store.activityStatus == .attention)
        store.handleIncomingInputBlock(nil)
        try await waitForClientCondition { shown == [true, false] }
        #expect(store.approvalCard == nil)
        #expect(store.history.entries.prefix(2).map(\.event) == [.promptClosed, .needsMac])
        await store.setAlerts(false)
        store.handleIncomingMacPrompt(.touchID)
        #expect(store.history.entries.first?.event == .needsMac)
        store.handleIncomingInputBlock(.screenLocked)
        #expect(store.history.entries.first?.event == .needsMac)
        #expect(store.sessionQuestion == nil)
        #expect(shown == [true, false])
    }

    @Test("A permission prompt still alerts during View-Only or missing Accessibility", arguments: [
        InputBlockReason.viewOnly, .accessibilityMissing
    ])
    func permissionPromptAlertsDuringRestrictions(block: InputBlockReason) async throws {
        let phone = try await AlertPhone.make()
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        var shown: [Bool] = []
        store.sessionNotice = SessionNotice { shown.append($0) }
        try await store.connect(to: #require(store.pairedHosts.first))
        try await waitForClientCondition { store.connectionState.isConnected }
        defer { Task { await store.disconnect(reason: "finished") } }
        await store.setAlerts(true)
        store.isSceneActive = false
        store.handleIncomingInputBlock(block)
        store.handleIncomingMacPrompt(.permission)
        #expect(store.sessionQuestion != nil)
        try await waitForClientCondition { shown == [true] }
        store.handleIncomingMacPrompt(nil)
        try await waitForClientCondition { shown == [true, false] }
        #expect(store.history.entries.prefix(2).map(\.event) == [.promptClosed, .needsMac])
    }

    @Test(
        "A tap can wait for the phone to read its paired keys, unless alerts are turned off",
        arguments: [true, false]
    )
    func tapDuringKeychainLock(disable: Bool) async throws {
        let keychain = SwitchableKeychainBackend()
        let phone = try await AlertPhone.make(keychain: keychain)
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        await store.setAlerts(true)
        let alert = try phone.alert(from: phone.mac, endsAt: UInt64(Date.now.timeIntervalSince1970) + 60)
        keychain.setReadError(.readFailed("Device Keychain is locked"))
        #expect(await !store.receiveAlert(alert, date: .now, tapped: true))
        #expect(!store.connectionState.isConnected && store.history.entries.isEmpty)
        if disable { await store.setAlerts(false) }
        keychain.setReadError(nil)
        await store.loadPairedHosts()
        if !disable {
            try await waitForClientCondition(timeout: .seconds(2)) { store.connectionState.isConnected }
            #expect(store.activeConnectedHostPublicKeyHex == phone.mac.publicKey.hexString)
            #expect(store.history.entries.filter { $0.event == .alert }.count == 1)
            await store.disconnect(reason: "finished")
        } else {
            #expect(!store.connectionState.isConnected && store.history.entries.isEmpty)
        }
    }

    @Test("Turning alerts off while App Lock holds a tap prevents a later connection")
    func disableWhileLocked() async throws {
        let phone = try await AlertPhone.make()
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        await store.setAlerts(true)
        try #require(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        try #require(store.faceIDLockController.isLocked)
        let alert = try phone.alert(from: phone.mac, endsAt: UInt64(Date.now.timeIntervalSince1970) + 60)
        try #require(await store.receiveAlert(alert, date: .now, tapped: true))
        let request = try #require(store.surfaceLaunchCoordinator.pendingRequest)
        #expect(request.source == .alert)
        await store.setAlerts(false)
        await store.setAlerts(true)
        _ = await store.unlockWithFaceID()
        #expect(!store.faceIDLockController.isLocked)
        #expect(store.surfaceLaunchCoordinator.outcome(for: request.sequence) == .cancelled)
        #expect(store.surfaceLaunchCoordinator.pendingRequest == nil)
        #expect(store.alerts.awaited == nil)
        #expect(!store.connectionState.isConnected)
    }

    @Test("Turning alerts off cancels a pending message about a missing request")
    func disableWhileWaiting() async throws {
        let phone = try await AlertPhone.make()
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        await store.setAlerts(true)
        store.alerts.timeToArrive = .milliseconds(100)
        try await store.connect(to: #require(phone.store.pairedHosts.first))
        try await waitForClientCondition { store.connectionState.isConnected }
        let alert = try phone.alert(from: phone.mac, endsAt: Self.now + 10)
        await store.openAlert(alert, atUnixSeconds: Self.now)
        await store.setAlerts(false)
        await store.setAlerts(true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.displayFocusState.surfaceNoticeBanner == nil)
        await store.disconnect(reason: "finished")
    }

    @Test("Only a new question in a background session posts an opted-in generic notice")
    func localNotice() async throws {
        let phone = try await AlertPhone.make()
        let store = phone.store
        store.alerts.receiver = FixedReceiver(permission: .allowed)
        var shown: [Bool] = []
        store.sessionNotice = SessionNotice { shown.append($0) }
        try await store.connect(to: #require(phone.store.pairedHosts.first))
        try await waitForClientCondition { store.connectionState.isConnected }
        let first = try ApprovalRequest.sample()
        store.isSceneActive = false
        store.applyApprovalControl(.approvalRequest(first))
        store.applyApprovalControl(.approvalEnded(id: first.id, .denied))
        await store.setAlerts(true)
        store.isSceneActive = true
        let second = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(second))
        store.isSceneActive = false
        store.applyApprovalControl(.approvalEnded(id: second.id, .withdrawn))
        #expect(shown.isEmpty)
        let third = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(third))
        store.applyApprovalControl(.approvalRequest(third))
        try await waitForClientCondition(timeout: .seconds(2)) { shown == [true] }
        store.applyApprovalControl(.approvalEnded(id: third.id, .denied))
        try await waitForClientCondition(timeout: .seconds(2)) { shown == [true, false] }
        try store.applyApprovalControl(.approvalRequest(.sample()))
        try await waitForClientCondition(timeout: .seconds(2)) { shown.last == true }
        store.isSceneActive = true
        try await waitForClientCondition(timeout: .seconds(2)) { shown == [true, false, true, false] }
        await store.disconnect(reason: "finished")
    }

    @Test("A local alert carries no identifier for a Mac, request, action or reply")
    func noticeCopy() {
        let notice = SessionNotice.request()
        #expect(notice.content.body == String(localized: "A Mac needs your answer."))
        #expect(notice.content.title.isEmpty && notice.content.subtitle.isEmpty)
        #expect(notice.content.userInfo.isEmpty)
        #expect(notice.content.categoryIdentifier == CloudAlert.notificationCategoryID)
        #expect(notice.trigger == nil)
    }
}
