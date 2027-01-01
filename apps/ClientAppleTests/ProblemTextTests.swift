import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

private let careRefusals = [
    (
        CareDenialReason.permissionDenied,
        "The Mac refused this. On the Mac, open Vetro, Settings, Permissions and allow App Management."
    ),
    (.disappeared, "This app isn’t on the Mac now. Refresh the list."),
    (.walkTimedOut, "The Mac needed too much time. Try again."),
    (.symlink, "The Mac can’t remove this app. Remove it on the Mac.")
]

@MainActor
@Suite("Each error says what happened and one next step", .serialized)
struct ProblemTextTests {
    private static let marker = "RAWMARKER"

    @Test("Each reason has two sentences and its own text [control:problem-table]")
    func eachReasonHasTwoSentences() async throws {
        let phone = try await SessionPhone.start()
        let texts = Self.textsOfRoutes + Self.textsOfFiles + Self.textsOfPower + Self.textsOfTheMac
            + SurfaceRejectionReason.allCases.map(phone.store.rejectionMessage)
            + BlackScreensRefusal.allCases.map(\.text)
            + SurfaceUnavailableReason.allCases.map(phone.store.unavailableMessage)
            + [phone.store.connectStoppedMessage("Studio"), phone.store.connectNotSavedMessage("Studio")]
            + [WindowRefusal.cannotMove, .notResponding, .tooLarge, .windowGone].map { $0.message(app: "Mail") }
        for text in texts.map({ String(localized: $0) }) {
            #expect(Self.sentenceCount(of: text) == 2, "\(text)")
        }
        let busy = try #require(RouteDiagnosticStatus.unreachable(.hostBusy).localizedDetail)
        #expect(String(localized: busy) == "Another device controls this Mac. Try again when it is free.")
        #expect(String(localized: ControlRefusal.text) == "The Mac doesn’t let this device control it. "
            + "In Vetro on the Mac, turn off View-Only and allow Accessibility.")
    }

    @Test("A raw error is only in Diagnostics, and a good connection deletes it [control:problem-no-raw-error]")
    func rawErrorsAreOnlyInDiagnostics() async throws {
        for text in Self.textsOfRoutes.map({ String(localized: $0) }) {
            #expect(!text.contains(Self.marker), "\(text)")
        }
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.showProblem("The check didn’t start. Try again.", causedBy: RawError(text: Self.marker))
        #expect(store.lastErrorMessage.map { String(localized: $0) } == "The check didn’t start. Try again.")
        let detail = try #require(store.supportDetail)
        #expect(detail.text.contains(Self.marker))

        let shown = try await recognizeRenderedLines(in: DiagnosticsSettingsView(store: store), style: .light)
            .map(\.text).joined(separator: " ")
        #expect(shown.contains("Last Technical Error"), "\(shown)")
        #expect(shown.contains(Self.marker), "\(shown)")

        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(store.supportDetail == nil)
        await phone.stop()
    }

    @Test("A connection that fails names the answer of the Mac [control:problem-connection]", arguments: [
        (NetworkAdapterError.hostBusy, "Another device controls this Mac. Try again when it is free."),
        (.unauthorizedPeer, "The Mac doesn’t know this device. Pair it again."),
        (
            .unverifiedHandshakeRejection(.unauthorizedPeer),
            "The connection failed. Check the network, then try again."
        ),
        (.unverifiedHandshakeRejection(.hostBusy), "The connection failed. Check the network, then try again."),
        (
            .protocolViolation(.unsupportedProtocolVersion(1)),
            "The two Vetro apps don’t match. Update Vetro on this device and on the Mac."
        ),
        (.connectionFailed("RAWMARKER"), "The connection failed. Check the network, then try again.")
    ])
    func failedConnectionNamesTheAnswer(error: NetworkAdapterError, text: String) {
        #expect(String(localized: ConnectionProblem.text(of: error)) == text)
    }

    @Test("A route with no answer gives a step that works from here [control:problem-no-answer]")
    func routeWithNoAnswerGivesAStep() throws {
        let routes: [(TransportRoute, String)] = try [
            (studioTailnetRoute(), "Tailscale doesn’t reach this Mac now. Open Settings, then Tailscale."),
            (
                .localNetwork(host: "192.168.1.24", port: 47800),
                "No Mac answers at 192.168.1.24. Make sure the Mac is awake and on the same network."
            ),
            (
                .cloudflareNamedTunnel(hostname: "mac.example.com"),
                "No Mac answers at mac.example.com. Check the address."
            )
        ]
        for (route, text) in routes {
            #expect(String(localized: ConnectionProblem.noAnswer(at: route)) == text)
        }
    }

    @Test("A route that was not tried hides no better answer [control:problem-earlier-answer]", arguments: [
        (NetworkAdapterError.requestTimedOut, true, false),
        (.requestTimedOut, false, true),
        (.tailscalePeerDenied("raw"), true, true)
    ])
    func untriedRouteHidesNoBetterAnswer(error: NetworkAdapterError, isSignedIn: Bool, isKept: Bool) throws {
        func keeps(_ error: NetworkAdapterError?) throws -> Bool {
            try ConnectionProblem.keeps(error, after: studioTailnetRoute(), hasTailscaleSignIn: isSignedIn)
        }
        #expect(try keeps(error) == isKept)
        #expect(try !keeps(nil))
    }

    @Test("A picture that comes too late leaves its text on the screen [control:problem-late-picture]")
    func latePictureLeavesItsText() async throws {
        let phone = try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .milliseconds(20))
        await phone.store.selectDisplay(1)
        let text: LocalizedStringResource = "The Mac did not change the picture in time. Try again."
        try await waitForClientCondition(label: "the question after the wait") {
            phone.store.displayFocusState.pendingRequestKind == .surfaceSync
        }
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == text)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A lost Session keeps its raw error out of the text until the next good connection [control:problem-lost]")
    func lostSessionKeepsItsRawErrorOut() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        try await store.connect(to: phone.studio)
        try await phone.waitForList()
        let session = try #require(phone.shelf.last)
        phone.shelf.holdNext()
        await session.simulateDrop()
        try await phone.wait("the raw error") { store.supportDetail?.text == "connectionClosed" }
        #expect(store.lastErrorMessage == nil)
        #expect(store.endedSession == nil)

        try await phone.wait("the held connection") { await phone.shelf.last?.hasVisitorAtGate == true }
        await phone.shelf.last?.openGate()
        try await phone.wait("the reconnection") { store.connectionState.isConnected }
        #expect(store.supportDetail == nil)
        await phone.stop()
    }

    @Test("A file that never left the phone names its own cause [control:problem-unsent-file]", arguments: [
        ("notes.txt", 0, UnsentFileReason.unreadable),
        (".hidden", 4, .badName)
    ])
    func unsentFileNamesItsCause(name: String, byteCount: Int, reason: UnsentFileReason) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: name)
        try Data(repeating: 7, count: byteCount).write(to: file)
        let last = Mutex(ClientFileTransferProgress.idle)
        await ClientFileDropSender().sendFile(
            at: file,
            over: .sample,
            sendBulk: { _ in Issue.record("The phone sent a frame") },
            onProgress: { progress in last.withLock { $0 = progress } }
        )
        #expect(last.withLock { $0 } == .unsent(fileName: name, reason: reason))
    }

    @Test("A quick action names what Cloudflare or Tailscale refused [control:problem-quick-action]", arguments: [
        (
            ShortPowerActionOutcome.authFailed(.cloudflareAccessSignInRequired),
            OSSurfacePowerError.cloudflareSignInNeeded
        ),
        (.authFailed(.cloudflareAccessDenied), .cloudflareDenied),
        (.authFailed(.hostRejectedClientKey), .authFailed),
        (.authFailed(.hostIdentityMismatch), .anotherMac),
        (.peerDeniedByHost(detail: "raw"), .peerDeniedByHost),
        (
            .unreachable(.tailnetNodeNotRunning),
            .routeProblem("Tailscale does not reach this Mac now. Open Settings, then Tailscale.")
        ),
        (
            .unreachable(.pairedDevicesUnreadable),
            .routeProblem("The Mac could not read its paired devices. Open Vetro on the Mac, then try again.")
        ),
        (.unreachable(.timedOut), .unreachable)
    ])
    func quickActionNamesTheRefusal(outcome: ShortPowerActionOutcome, error: OSSurfacePowerError) {
        #expect(OSSurfacePowerError(outcome) == error)
    }

    @Test(
        "A quick action that stops with App Lock off does not name App Lock [control:problem-stopped-action]",
        .timeLimit(.minutes(1))
    )
    func stoppedQuickActionDoesNotNameAppLock() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        _ = try store.identityStore.loadOrCreateStaticKey()
        let hasStarted = Mutex(false)
        store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            hasStarted.withLock { $0 = true }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard await request.canSendPowerFrame() else {
                throw .powerActionCancelledByCaller
            }
            throw .requestTimedOut
        }
        store.isSceneActive = false
        _ = await store.handleOSSurfacePowerRequest(OSSurfacePowerRequest(
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: phone.studio.publicKeyHex),
            action: .lock,
            source: .controlCenter
        ))
        await store.handleScenePhaseChange(.active)
        try await phone.wait("the start of the action") { hasStarted.withLock { $0 } }

        await store.handleScenePhaseChange(.background)

        try await phone.wait("the end of the action") { store.lastErrorMessage != nil }
        #expect(store.lastErrorMessage.map { String(localized: $0) }
            == "This stopped before the Mac got the request. Try again.")
    }

    @Test("Remove App names the cause that the Mac gives [control:problem-remove-app]", arguments: careRefusals)
    func removeAppNamesTheCause(reason: CareDenialReason, text: String) throws {
        let result = try CareActionResult(
            requestID: UUID(),
            previewID: nil,
            action: .uninstallPreview,
            status: .refusedPolicy,
            skippedEntries: [CareSkippedEntry(path: "/Applications/Notes.app", reason: reason)]
        )
        #expect(String(localized: ClientCareCopy.statusMessage(for: result)) == text)
    }

    @Test("An app of the administrator says why it stays and what to do at the Mac [control:problem-administrator-app]")
    func administratorAppSaysWhyItStays() {
        #expect(String(localized: ClientCareCopy.keptAppLabel(.permissionDenied))
            == "macOS wants an administrator password for this app, so move it to the Trash on the Mac.")
        #expect(ClientCareCopy.keptAppLabel(.runningApp) == ClientCareCopy.denialReasonLabel(.runningApp))
    }

    @Test("The help below the paths uses the words of the rows in nine languages [control:problem-path-words]")
    func helpUsesTheWordsOfTheRows() throws {
        let strings = try StringCatalogFile.load(from: Self.apps.appending(path: "ClientApple/Localizable.xcstrings"))
            .strings
        let help = try #require(strings.first { $0.key.hasPrefix("Direct is a straight path") }?.value.localizations)
        for language in StringCatalogTests.expectedLanguages {
            let text = try #require(help[language]?.stringUnit?.value)
            for path in [TailnetPeerPath.direct, .peerRelay, .relay, .idle, .offline] {
                let word = try #require(strings[path.word.key]?.localizations?[language]?.stringUnit?.value)
                #expect(text.contains(word), "\(language): \(word)")
            }
        }
    }

    @Test("Saved data of a newer version asks for an update, not for an unlock [control:problem-saved-data]")
    func savedDataOfANewerVersionAsksForAnUpdate() {
        let newer = ClientKeychainError.decodingFailed(Self.marker)
        let locked = ClientKeychainError.readFailed(Self.marker)
        #expect(String(localized: SavedDataProblem.ofMacs(newer)).contains("Update Vetro"))
        #expect(String(localized: SavedDataProblem.ofGroups(newer)).contains("Update Vetro"))
        #expect(String(localized: SavedDataProblem.ofMacs(locked)).contains("Unlock it"))
        #expect(String(localized: SavedDataProblem.ofGroups(locked)).contains("Unlock it"))
    }

    @Test("No text of the phone holds an internal word in nine languages [control:text-internal-names]", arguments: [
        "ClientApple/Localizable.xcstrings",
        "ClientApple/Widgets/Localizable.xcstrings",
        "ClientApple/InfoPlist.xcstrings"
    ])
    func noTextHoldsAnInternalWord(path: String) throws {
        let catalog = try StringCatalogFile.load(from: Self.apps.appending(path: path))
        for (key, entry) in catalog.strings where !InternalWords.allowedTexts.contains(key) {
            for (language, localization) in entry.localizations ?? [:] {
                for text in StringCatalogAudit.collectLeafValues(from: localization) {
                    #expect(InternalWords.found(in: text, language: language) == nil, "\(language): \(text)")
                }
            }
        }
    }

    @Test("The word check finds a planted word [control:text-planted-word]")
    func wordCheckFindsAPlantedWord() {
        #expect(InternalWords.found(in: "The Host rejected this key.") == "Host")
        #expect(InternalWords.found(in: "Der Mac ist nicht im Tailnet.") == "Tailnet")
        #expect(InternalWords.found(in: "Speculative and purgeable memory") == "Speculative")
        #expect(InternalWords.found(in: "Hostがこのキーを拒否しました。") == "Host")
        #expect(InternalWords.found(in: "ホストがこのキーを拒否しました。", language: "ja") == "ホスト")
        #expect(InternalWords.found(in: "호스트가 이 키를 거부했습니다.", language: "ko") == "호스트")
        #expect(InternalWords.found(in: "主机拒绝了此密钥。", language: "zh-Hans") == "主机")
        #expect(InternalWords.found(in: "Another ghost. A clientele. La clientèle.") == nil)
    }

    private static let textsOfRoutes = RouteDiagnosticStatus.samples(detail: marker).compactMap(\.localizedDetail)

    private static let textsOfFiles = FileTransferFailure.allCases.filter { $0 != .cancelledByClient }
        .map(ClientFileTransferProgress.failureMessage) + unsentFiles.map(\.message)
        + clipboard.compactMap(\.noticeText) + ClipboardNotice.allCases.map(\.message)
        + [ClientPhotoQueue.State.notLoaded, .failed(.tooLarge)].map(\.text)

    private static let unsentFiles: [UnsentFileReason] = [
        .unreadable, .badName, .macTakesLess, .macNeedsSpace(missingBytes: 3_000_000_000)
    ]

    private static let clipboard: [ClientClipboardPushStatus] = [
        .empty, .tooLarge, .imageTooLarge(URL(filePath: "/a.png")), .imageRefused, .macTooOld, .busy,
        .macIsLocked
    ]

    private static let textsOfTheMac = UnlockActionStatus.allCases
        .filter { ![.unlocked, .refusedNotLocked].contains($0) }
        .map { WorkspaceStore.macUnlockNotice(for: $0) }
        + HostUpdateFailureReason.allCases.filter { $0 != .cancelled }.map(ClientHostUpdateCopy.failureMessage)
        + LAContextBiometryType.allCases.map(biometryPresentation)
        .flatMap { [$0.lockoutMessage, $0.unavailableMessage] }
        + CareDenialReason.allCases.map { ClientCareCopy.refusalMessage(for: $0) }
        + [CareActionStatus.refusedViewOnly, .failed, .refusedNotReady].map { CleanupCopy.problem(.refused($0)) }
        + [CleanupProblem.notSent, .locked, .macLocked].map(CleanupCopy.problem)
        + [ControlRefusal.text] + dictation.map(\.userMessage)

    private static let dictation: [DictationBackendError] = [
        .permissionDenied, .unsupportedLocale, .onDeviceAssetUnavailable, .audioEngineFailed("raw"),
        .analyzerFailed("raw")
    ]

    private static var textsOfPower: [LocalizedStringResource] {
        let errors: [OSSurfacePowerError] = [
            .appLocked, .keychainLocked, .busyPairing, .hostNotFound, .needsPlan, .hostViewOnly, .hostNotReady,
            .hostFailed, .hostUnsupported, .protocolVersionMismatch(1), .authFailed, .anotherMac,
            .cloudflareSignInNeeded, .cloudflareDenied, .peerDeniedByHost, .replyUncertain, .cancelled, .unreachable
        ]
        let wakes: [OSSurfaceWakeError] = [
            .appLocked, .keychainLocked, .busyPairing, .hostNotFound, .needsPlan, .missingEntitlement,
            .localNetworkPermissionDenied, .missingMACAddress, .notOnLocalNetwork, .authFailed,
            .protocolVersionMismatch(1), .timedOut, .broadcastFailed
        ]
        return errors.flatMap { error in
            [HostPowerControlAction.lock, .sleep].map { action in
                OSSurfacePowerDialogCopy.message(for: .failed(error), action: action, hostName: "Studio Mac")
            }
        } + wakes.map { OSSurfaceWakeDialogCopy.message(for: .failed($0), hostName: "Studio Mac") }
    }

    private static var apps: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func sentenceCount(of text: String) -> Int {
        text.matches(of: /[.!?](?:\s|$)/).count
    }
}

extension LocalizedStringResource {
    static func noMac(at address: String) -> Self {
        "No Mac answers at \(address). Make sure that the Mac is awake and on the same network."
    }
}

private struct RawError: Error {
    let text: String
}

enum InternalWords {
    static let allowedTexts: Set = [
        "Client ID", "Service Token", "Save Service Token", "CF-Access-Client-Id", "CF-Access-Client-Secret",
        "Recommended. This device keeps the Service Token safe.", "The Service Token is saved on this device.",
        "This device could not save the Service Token. Unlock this device, then try again."
    ]

    static func found(in text: String, language: String = "en") -> String? {
        let latin = text.matches(of: /[\p{Script=Latin}\p{N}]+/).map { String($0.output) }
        return latin.first { words.contains($0.lowercased()) } ?? translated[language]?.first(where: text.contains)
    }

    private static let translated = [
        "ja": ["ホスト", "クライアント", "トークン", "キーチェーン"],
        "ko": ["호스트", "클라이언트", "토큰", "키체인"],
        "zh-Hans": ["主机", "客户端", "令牌", "钥匙串"]
    ]

    private static let words: Set = [
        "host", "hosts", "client", "clients", "tailnet", "tailnets", "handshake", "protocol", "payload", "endpoint",
        "endpoints", "nonce", "jwks", "wss", "localapi", "cloudflared", "noise", "ikpsk2", "base64url", "x25519",
        "idr", "keychain", "token", "tokens", "revision", "bundle", "multicast", "packet", "keyframe", "codec",
        "quic", "websocket", "decoder", "frames", "surface", "snapshot", "daemon", "socket", "tcc",
        "speculative", "purgeable"
    ]
}

extension RouteDiagnosticStatus {
    static func samples(detail: String) -> [Self] {
        let unreachable: [RouteUnreachableReason] = [
            .tailnetNodeNotRunning,
            .hostResolutionFailed(host: "mac.local"),
            .timedOut,
            .dualWSSProberNotConfigured,
            .tailscaleLocalAPIUnavailable(detail: detail),
            .hostBusy,
            .pairedDevicesUnreadable,
            .connectionFailed(detail: detail),
            .connectionClosedBeforeHandshake,
            .cloudflareJWKSUnavailable(detail: detail),
            .quickTunnelDisabled,
            .quickTunnelExpired,
            .dualWSSMediaLaneFailed(detail: detail),
            .differentAppVersion,
            .cloudflaredUnavailable(detail: detail),
            .transportError(detail: detail)
        ]
        return [
            .reachable(latencyMs: 12),
            .authFailed(.hostRejectedClientKey),
            .authFailed(.hostIdentityMismatch),
            .authFailed(.cloudflareAccessSignInRequired),
            .authFailed(.cloudflareAccessDenied),
            .authFailed(.quickTunnelApprovalDenied),
            .peerDeniedByHost(detail: detail)
        ] + unreachable.map { .unreachable($0) }
    }
}
