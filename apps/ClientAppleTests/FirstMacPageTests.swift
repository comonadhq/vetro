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
    @Test(
        "The title of the first screen is in the middle [control:first-page-title]",
        arguments: [402, 1032] as [CGFloat]
    )
    func titleIsInTheMiddle(width: CGFloat) async throws {
        let screen = WorkspaceRootView(store: Self.makeStore(), isPadOverride: width > 500)
        let lines = try await recognizeRenderedLines(in: screen, size: CGSize(width: width, height: 874), style: .light)
        let title = try #require(lines.first { $0.text == "Vetro" }, "\(lines)")
        #expect(abs(title.midX - 0.5) * width < 3)
    }

    @Test("The first screen names the Wi-Fi, the address and what the Mac does [control:first-page-steps]")
    func firstScreenNamesTheSteps() async throws {
        let words = try await Self.words(on: FirstMacPage(store: Self.makeStore(), isWide: false) { _ in })
        for text in ["same Wi-Fi", "Open this address", "Send to Mac", "Follow the steps there", "Open Pair Device"] {
            #expect(words.contains(text), "\(text) in \(words)")
        }
        #expect(!words.contains("iOS now asks"))
    }

    @Test("A found Mac takes the place of the download, with a way to the steps [control:first-page-found]")
    func foundMacTakesThePlaceOfTheDownload() async throws {
        let words = try await Self.words(on: MacSetupCard(found: ["Studio Mac"]))
        #expect(words.contains("Studio Mac is ready"), "\(words)")
        #expect(words.contains("Set Up Another Mac"), "\(words)")
        #expect(!words.contains("Send to Mac"), "\(words)")
    }

    @Test("A sent address keeps its check mark until a Mac is paired [control:first-page-sent]")
    func sentAddressStaysUntilAPairing() async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.sent.\(UUID().uuidString)"))
        let store = Self.makeStore(defaults: defaults)
        store.noteAddressSent(true)
        let words = try await Self.words(on: MacSetupCard(isSent: true))
        #expect(words.contains("Sent. Open it on your Mac."), "\(words)")

        let next = Self.makeStore(defaults: defaults)
        await next.startDiscoveryAndLoad()
        #expect(next.nearby.hasSentAddress)
        _ = try await next.pairWithQRURI(FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI())
        #expect(!next.nearby.hasSentAddress)
        let last = Self.makeStore(defaults: defaults)
        await last.startDiscoveryAndLoad()
        #expect(!last.nearby.hasSentAddress)
    }

    @Test("On an iPad, the steps and their button stay together in the middle [control:first-page-ipad]", arguments: [
        CGSize(width: 1032, height: 1376), CGSize(width: 1376, height: 1032)
    ])
    func stepsAndButtonStayTogether(size: CGSize) async throws {
        let screen = WorkspaceRootView(store: Self.makeStore(), isPadOverride: true)
            .environment(\.horizontalSizeClass, .regular)
        let lines = try await recognizeRenderedLines(in: screen, size: size, style: .light)
        let step = try #require(lines.first { $0.text.contains("Follow the steps") }, "\(lines)")
        let button = try #require(lines.first { $0.text.contains("Scan the Code") }, "\(lines)")
        #expect((button.midYFromTop - step.midYFromTop) * size.height < 150)
        #expect(button.midYFromTop < 0.8)
        let title = try #require(lines.first { $0.text.contains("Control your Mac") }, "\(lines)")
        #expect((title.midX < 0.45) == (size.width > size.height))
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

    @Test("A camera that is off or missing gives one way on [control:client-pair-no-camera]", arguments: [
        (CameraAccess.off, ["Vetro can’t use the camera", "Open Settings", "Enter Details Instead"]),
        (.missing, ["This device has no camera", "Paste the Pairing Link", "Enter Details Instead"])
    ])
    func noCameraGivesOneWayOn(camera: CameraAccess, texts: [String]) async throws {
        let words = try await Self.words(on: PairingSheetView(store: Self.makeStore(), camera: camera) { _ in })
        for text in texts {
            #expect(words.contains(text), "\(text) in \(words)")
        }
        #expect(!words.contains("Point the camera"), "\(words)")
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
        #expect(ConnectingView(store: Self.makeStore(), attempt: attempt).helpTime == .seconds(4))
        for (helpTime, asks) in [(Duration.zero, true), (.seconds(60), false)] {
            var isDone = false
            var end: ContinuousClock.Instant?
            let clock = ContinuousClock()
            let view = ConnectingView(store: Self.makeStore(), attempt: attempt, helpTime: helpTime)
            let lines = try await recognizeRenderedLines(in: view, style: .light) {
                let limit = end ?? clock.now + .milliseconds(1500)
                end = limit
                isDone = clock.now > limit
                return isDone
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
