import CoreGraphics
import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Each function has one place on the phone", .serialized)
struct FunctionHomesTests {
    @Test("Settings and Mac Details open over a Session, and the Mac gets no key [control:settings-in-session]")
    func pagesOpenOverASession() async throws {
        let lock = FaceIDLockController(
            authPort: FixedBiometryFixturePort(biometry: .faceID),
            preferences: InMemoryClientPreferenceBackend()
        )
        let phone = try await makeDisplayFocusClientFixture(lock: lock)
        let host = try #require(phone.store.pairedHosts.first)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(
                store: phone.store,
                observesHardwareInput: false
            ))
            window.rootViewController = root
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the first layout") { phone.store.deviceDisplay.fit != nil }
            for page in [WorkspacePage.settings, .macDetails(host)] {
                phone.store.openPage = page
                try await waitForClientCondition(timeout: .seconds(8), label: "\(page.id) opens") {
                    root.presentedViewController != nil && phone.store.isModalPresented
                }
                await phone.store.triggerShortcut(.copy)
                #expect(phone.store.connectionState.isConnected)
                #expect(await phone.transport.sentSurfaceInputs.isEmpty)

                phone.store.openPage = nil
                try await waitForClientCondition(timeout: .seconds(8), label: "\(page.id) closes") {
                    root.presentedViewController == nil && !phone.store.isModalPresented
                }
            }
            try await waitForClientCondition(label: "the keys work again") { phone.store.isWorkspaceFocused }
            await phone.store.triggerShortcut(.copy)
            try await waitForClientCondition(label: "one shortcut") {
                await phone.transport.sentSurfaceInputs.count == 2
            }

            lock.enableLock()
            phone.store.openPage = .settings
            try await waitForClientCondition(label: "the page") { root.presentedViewController != nil }
            await phone.store.handleScenePhaseChange(.background)
            try await waitForClientCondition(label: "no page behind the lock") {
                root.presentedViewController == nil
            }
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A function of Care opens the page Care, and This Mac else shows its tiles [control:mac-care-link]",
        arguments: [VetroFunction.freeUpSpace, .lockMac, nil]
    )
    func careFunctionOpensCare(function: VetroFunction?) async throws {
        let phone = try await makeDisplayFocusClientFixture()
        phone.store.shownFunction = function
        let panel = MacPanelView(
            store: phone.store,
            hostName: "Studio Mac",
            actions: MacPanelActions(openFileImporter: {}, openMacDetails: {}, openSettings: {}),
            closeThen: { $0() }
        )

        let text = try await recognizeRenderedLines(in: panel, size: CGSize(width: 402, height: 874), style: .light)
            .map(\.text).joined(separator: " ")

        let isCare = function == .freeUpSpace
        #expect(text.contains("Free Up Space") == isCare, "\(text)")
        #expect(text.contains("Finds files that the Mac") == isCare, "\(text)")
        #expect(text.contains("Send to Mac") != isCare, "\(text)")
        #expect(text.contains("Lock Mac") != isCare, "\(text)")
        #expect(!text.contains("End Session"), "\(text)")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("This Mac opens as high as it can, and a message never makes it lower")
    func thisMacUsesTheFullScreenWhenItMust() {
        func height(_ page: CGFloat, message: CGFloat = 0, rows: Set<PageRow> = []) -> Set<PresentationDetent> {
            MacPanelView.detents(page: page, message: message, screenHeight: 650, rows: rows)
        }
        #expect(height(640) == [.height(640), .large])
        #expect(height(641) == [.height(640), .large])
        let rows: Set = [PageRow(top: 560, bottom: 630), PageRow(top: 640, bottom: 710)]
        #expect(height(900, rows: rows) == [.height(612.5), .large])
        #expect(height(600, message: 40) == [.height(640), .large])
        #expect(height(900, message: 20, rows: rows) == [.height(632.5), .large])
        #expect(height(630, message: 90, rows: [PageRow(top: 460, bottom: 530)]) == [.height(640), .large])
    }

    @Test(
        "Each switch and each mode of This Mac changes its own state [control:mac-panel-switches]",
        arguments: [true, false]
    )
    func eachSwitchChangesItsOwnState(isPhone: Bool) async throws {
        let phone = try await makeDisplayFocusClientFixture(isPhone: isPhone)
        let store = phone.store
        #expect(store.macSwitches.map(\.function) == [.macSound, .clipboardSync, .shortcutBar])
        #expect(store.macModes.map(\.function) == (isPhone ? [.gamepad] : [.gamepad, .pencil]))
        var actions: [VetroAction] {
            store.macSwitches + store.macModes
        }
        for index in actions.indices {
            var expected = actions.map(\.isOn)
            await actions[index].run()
            expected[index].toggle()
            if actions[index].function == .pencil {
                expected[index - 1] = false
            }
            #expect(actions.map(\.isOn) == expected)
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Mac Details shows its own Mac during a Session with another one [control:mac-details-one-mac]")
    func macDetailsShowsItsOwnMac() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let other = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: String(repeating: "b", count: 64),
            endpoints: ["lan://192.168.1.31:47800", "cf://book.example.com"],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(other)
        try await store.saveCloudflareServiceToken(
            clientID: "id",
            clientSecret: "secret",
            forHostname: "studio.example.com"
        )
        await store.loadPairedHosts()

        let signedOut = try await text(of: other, in: store)
        #expect(signedOut.contains("MacBook Pro"))
        #expect(signedOut.contains("Ways to MacBook Pro"), "\(signedOut)")
        #expect(!signedOut.contains("Studio Mac"))
        #expect(signedOut.contains("Signed out"), "\(signedOut)")

        try await store.saveCloudflareServiceToken(
            clientID: "id",
            clientSecret: "secret",
            forHostname: "book.example.com"
        )
        let signedIn = try await text(of: other, in: store)
        #expect(signedIn.contains("Signed in"), "\(signedIn)")

        await store.removeHost(other)
        #expect(store.connectionState.isConnected)
        #expect(store.pairedHosts.map(\.hostName) == ["Studio Mac"])
        await store.disconnect(reason: "test complete")
    }

    @Test("A saved Cloudflare sign-in gives its answer to the caller, and not to Back [control:cf-sign-in-answer]")
    func savedSignInAnswersTheCaller() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        var answers = 0
        let sheet = CloudflareAuthSheetView(store: phone.store, hostname: "mac.example.com") { answers += 1 }
        sheet.onCredentialsUpdated()
        #expect(answers == 1)
        #expect(sheet.onBack == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Wake Mac is off for the Mac of the Session [control:wake-not-in-session]")
    func wakeIsOffForTheMacOfTheSession() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        phone.store.wakeEntitlementStatusProvider = { .granted }
        let host = try #require(phone.store.pairedHosts.first)
        #expect(try await text(of: host, in: phone.store).contains("This Mac is awake"))
        await phone.store.disconnect(reason: "test complete")
        #expect(try await text(of: host, in: phone.store).contains("does not know how to wake"))
    }

    @Test("A build with no permission to wake has no row and no search result for it [control:wake-not-in-build]")
    func buildWithNoPermissionSaysNothing() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let host = try #require(phone.store.pairedHosts.first)
        await phone.store.disconnect(reason: "test complete")
        for (status, isShown) in [(WakeOnLANEntitlementStatus.missing, false), (.granted, true)] {
            phone.store.wakeEntitlementStatusProvider = { status }
            for query in ["Wake Mac", "wake"] {
                let found = FunctionResults(query: query, macs: [host], facts: phone.store.functionFacts)
                #expect(found.all.contains { $0.function == .wakeMac } == isShown, "\(query) \(status)")
            }
            let page = try await text(of: host, in: phone.store)
            #expect(page.contains("Check Again"), "\(page)")
            #expect(page.localizedStandardContains("wake") == isShown, "\(status) \(page)")
        }
    }

    private func text(of host: PairedHostRecord, in store: WorkspaceStore) async throws -> String {
        let signInIsRead = ContinuousClock.now + .milliseconds(500)
        return try await recognizeRenderedLines(
            in: MacDetailsSheetView(store: store, host: host),
            size: CGSize(width: 402, height: 1200),
            style: .light,
            waitUntil: { ContinuousClock.now > signInIsRead }
        ).map(\.text).joined(separator: " ")
    }
}
