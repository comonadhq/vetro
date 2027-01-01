import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

struct ScannerFaceCase: Sendable {
    let camera: CameraAccess
    let needsTap: Bool
    var found: ScannedMac?
    let face: ScannerFace
    let hasViewfinder: Bool
}

@MainActor
@Suite("The first screen leads to the code", .serialized)
struct FirstMacPageTests {
    @Test("A sent address keeps its check mark until a Mac is paired [control:first-page-sent]")
    func sentAddressStaysUntilAPairing() async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.sent.\(UUID().uuidString)"))
        let store = Self.makeStore(defaults: defaults)
        store.noteAddressSent(true)

        let next = Self.makeStore(defaults: defaults)
        await next.startDiscoveryAndLoad()
        #expect(next.nearby.hasSentAddress)
        _ = try await next.pairWithQRURI(FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI())
        #expect(!next.nearby.hasSentAddress)
        let last = Self.makeStore(defaults: defaults)
        await last.startDiscoveryAndLoad()
        #expect(!last.nearby.hasSentAddress)
    }

    @Test("The square shows one state at a time [control:scanner-face]", arguments: [
        ScannerFaceCase(camera: .ready, needsTap: false, face: .camera(.ready), hasViewfinder: true),
        ScannerFaceCase(camera: .ready, needsTap: true, face: .stopped, hasViewfinder: true),
        ScannerFaceCase(camera: .off, needsTap: true, face: .camera(.off), hasViewfinder: false),
        ScannerFaceCase(camera: .missing, needsTap: false, face: .camera(.missing), hasViewfinder: false),
        ScannerFaceCase(
            camera: .ready,
            needsTap: false,
            found: ScannedMac(name: "Studio Mac"),
            face: .found(ScannedMac(name: "Studio Mac")),
            hasViewfinder: true
        )
    ])
    func squareShowsOneState(row: ScannerFaceCase) {
        let face = ScannerFace(camera: row.camera, needsTap: row.needsTap, found: row.found)
        #expect(face == row.face)
        #expect(face.hasViewfinder == row.hasViewfinder)
    }

    @Test("A read code names its Mac, and the digits show large in the square [control:client-pair-found]")
    func readCodeNamesItsMac() async throws {
        let store = Self.makeStore()
        store.connectionState = .pairing(provisionalSAS: nil)
        let sheet = PairingSheetView(
            store: store,
            camera: .ready,
            attempt: PairingAttempt(foundMac: "Studio Mac")
        ) { _ in }
        let words = try await Self.words(on: sheet)
        #expect(words.contains("Studio Mac"), "\(words)")
        #expect(words.contains("Pairing"), "\(words)")
        #expect(!words.contains("is paired"), "\(words)")
        #expect(!words.contains("Point the camera"), "\(words)")

        store.connectionState = .pairing(provisionalSAS: "482913")
        let question = try await Self.words(on: sheet)
        #expect(question.contains("482913"), "\(question)")
        #expect(question.contains("show the same number"), "\(question)")
    }

    @Test("A pasted link always shows the digits, and a scan does not [control:client-pair-paste]")
    func pastedLinkShowsTheDigits() async throws {
        let transport = CodeWatchingTransport()
        let store = Self.makeStore(transport: transport)
        let link = try FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()
        for source in [PairingAuthRetrySource.link(link), .qrURI(link)] {
            let attempt = PairingAttempt()
            attempt.start(source, in: store) { _ in }
            try await waitForClientCondition { !attempt.isRunning }
        }
        #expect(await transport.gaveCode == [true, false])

        let attempt = PairingAttempt()
        attempt.start(.link("https://example.com"), in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(attempt.errorMessage == ClientPairingError.invalidQRCode("").linkSentence)
    }

    @Test("A pasted link keeps its digits when the person goes back [control:client-pair-back]")
    func digitsStayAfterBack() async throws {
        let transport = CodeWatchingTransport(isHeld: true)
        let store = Self.makeStore(transport: transport)
        let attempt = PairingAttempt()
        let link = try FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()
        attempt.start(.link(link), in: store) { _ in }
        try await waitForClientCondition(label: "the pairing") { await transport.gaveCode == [true] }
        #expect(attempt.foundMac == "Studio Mac")
        #expect(!attempt.isFromCamera)
        store.connectionState = .pairing(provisionalSAS: "482913")

        let words = try await Self.words(on: PairingSheetView(store: store, camera: .off, attempt: attempt) { _ in })
        #expect(words.contains("482913"), "\(words)")
        #expect(!words.contains("Vetro read the code"), "\(words)")
        #expect(attempt.notice == nil)
        await transport.release()
        try await waitForClientCondition { !attempt.isRunning }
    }

    @Test("Only an action that leaves this device counts as sent [control:first-page-share]", arguments: [
        (UIActivity.ActivityType?.some(.airDrop), true),
        (.message, true),
        (.mail, true),
        (.copyToPasteboard, false),
        (.print, false),
        (.addToReadingList, false),
        (UIActivity.ActivityType("com.apple.DocumentManagerUICore.SaveToFiles"), false),
        (UIActivity.ActivityType("com.apple.mobilenotes.SharingExtension"), false),
        (nil, false)
    ])
    func onlyAnActionThatLeavesCounts(activity: UIActivity.ActivityType?, isSent: Bool) {
        #expect(SendToMacButton.leavesThisDevice(activity) == isSent)
    }

    @Test("A slow connection asks if the Mac is awake [control:connecting-help]")
    func slowConnectionAsks() async throws {
        let attempt = PendingConnectAttempt(
            token: UUID(),
            hostPublicKeyHex: "aa",
            hostName: "Studio Mac",
            macSeenAtUnixSeconds: nil,
            way: .wifi,
            hasPlan: true
        )
        let usual = ConnectingView(store: Self.makeStore(), attempt: attempt)
        #expect(usual.helpTime == .seconds(4) && usual.secondTapTime == .milliseconds(600))
        for (helpTime, asks) in [(Duration.zero, true), (.seconds(60), false)] {
            var end: ContinuousClock.Instant?
            let view = ConnectingView(
                store: Self.makeStore(),
                attempt: attempt,
                helpTime: helpTime,
                secondTapTime: .zero
            ).transaction { $0.animation = nil }
            let lines = try await recognizeRenderedLines(in: view, style: .light) {
                let limit = end ?? ContinuousClock.now + .milliseconds(asks ? 300 : 30)
                end = limit
                return ContinuousClock.now > limit
            }
            #expect(lines.contains { $0.text.contains("Still trying") } == asks, "\(lines)")
        }
    }

    private static func words(on view: some View) async throws -> String {
        try await recognizeRenderedLines(in: view, style: .light).map(\.text).joined(separator: " ")
    }

    private static func makeStore(
        transport: CodeWatchingTransport = CodeWatchingTransport(),
        defaults: UserDefaults? = nil
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { 1_900_000_000 },
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
    }
}
