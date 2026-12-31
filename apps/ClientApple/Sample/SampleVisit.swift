import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI

@MainActor
final class SampleVisit {
    static let defaultsName = "uk.co.comonad.vetro.client.sample"
    static let pictureSize = CGSize(width: 1920, height: 1200)
    private static let surfaceRevision: UInt64 = 1

    let store: WorkspaceStore
    let defaults: UserDefaults
    private(set) var mac: SampleMac
    private var needsPicture = false
    private var isDrawing = false

    init?(
        beside live: WorkspaceStore,
        desktop: SampleDesktop = .translated(),
        renderer: HardwareVideoRenderer = HardwareVideoRenderer()
    ) {
        guard let defaults = UserDefaults(suiteName: Self.defaultsName), let surface = try? Self.surface() else {
            return nil
        }
        defaults.removePersistentDomain(forName: Self.defaultsName)
        self.defaults = defaults
        mac = SampleMac(desktop: desktop)
        store = Self.makeStore(beside: live, defaults: defaults, renderer: renderer)
        store.sampleReceiver = SampleReceiver(
            input: { [weak self] in self?.receive($0) },
            kind: { [weak self] in self?.kind(of: $0) ?? .unknown },
            end: { [weak live] in live?.endSample() }
        )
        renderer.onRequestKeyframe = { [weak self] in self?.draw() }
        store.connectionState = .connected(
            hostName: String(localized: "Sample Mac"),
            displays: [DisplayDescriptor(id: 1, name: "Sample Mac", width: 1200, height: 750, scaleFactor: 2)],
            hostInputEnabled: true
        )
        store.applySurfaceChanged(surface)
        store.startScreen()
        store.startPracticeIfNeeded()
        draw()
    }

    func follow(_ phase: ScenePhase) {
        store.applyScenePhaseChangeSynchronously(phase)
        if needsPicture {
            draw()
        }
    }

    func end() {
        store.cancelDictationSynchronously(reason: .disconnected)
        store.stopDictationDownload()
        store.cancelScrollMomentum(emitEndedIfDispatched: false)
        store.guide.closing?.cancel()
        defaults.removePersistentDomain(forName: Self.defaultsName)
    }

    private func kind(of question: PointQuestion) -> PointKind {
        SampleMac.point(x: question.normalizedX, y: question.normalizedY).map(mac.kind) ?? .unknown
    }

    private func receive(_ event: InputEvent) {
        let last = mac
        mac = last.after(event)
        if mac.desktop != last.desktop {
            draw()
        }
        if mac.desktop.typed != last.desktop.typed || mac.desktop.tasks != last.desktop.tasks {
            showTextCursor()
        }
        if mac.refusals != last.refusals, store.displayFocusState.surfaceNoticeBanner == nil {
            store.displayFocusState.surfaceNoticeBanner = "This works with your own Mac."
        }
    }

    private func showTextCursor() {
        let (caret, area) = (mac.desktop.caret, SampleDesktop.size)
        func share(_ value: CGFloat, of whole: CGFloat) -> Float {
            Float(min(max(value / whole, 0), 1))
        }
        let place = try? TextCursorPlace(
            surfaceRevision: Self.surfaceRevision,
            left: share(caret.minX, of: area.width),
            top: share(caret.minY, of: area.height),
            right: share(caret.maxX, of: area.width),
            bottom: share(caret.maxY, of: area.height)
        )
        store.textFocus = TextFocus(field: 1, isOneLine: false, cursor: place)
        store.showTextCursor()
    }

    private func draw() {
        needsPicture = true
        guard !isDrawing, store.isSceneActive else {
            return
        }
        isDrawing = true
        Task { [weak self] in await self?.drawNewest() }
    }

    private func drawNewest() async {
        while needsPicture, store.isSceneActive {
            needsPicture = false
            guard let picture = await mac.desktop.frame(pixels: Self.pictureSize) else {
                break
            }
            if store.isSceneActive {
                store.videoRenderer.present(
                    picture, size: Self.pictureSize, surfaceRevision: Self.surfaceRevision
                )
            } else {
                needsPicture = true
            }
        }
        isDrawing = false
    }

    private static func surface() throws(ProtocolError) -> SurfaceOutcome {
        try SurfaceOutcome(
            requestID: nil,
            surfaceRevision: surfaceRevision,
            surface: .display(DisplaySurfaceInfo(
                displayID: 1,
                isVirtual: false,
                aspect: nil,
                width: 1200,
                height: 750,
                scaleFactor: 2
            ))
        )
    }

    private static func makeStore(
        beside live: WorkspaceStore,
        defaults: UserDefaults,
        renderer: HardwareVideoRenderer
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let preferences = InMemoryClientPreferenceBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: renderer,
            faceIDLockController: FaceIDLockController(preferences: preferences),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(readBiometricState: { nil }),
            enableBonjour: false,
            clock: live.clock,
            tailnetSettings: ClientTailnetSettings(defaults: defaults),
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(
                dictationBackend: live.dictationBackend,
                dictationLocale: live.productivityConfig.dictationLocale
            )
        )
        store.alerts = ClientAlerts(preferences: preferences)
        store.setScreenStaysOn = { _ in }
        store.privacyCoverCoordinator.observeSceneDeactivation(onDeactivate: { _ in }, onBackground: { _ in })
        store.productivity.dictationLanguages = live.dictationLanguages
        store.screenState.isLeftHanded = live.isLeftHanded
        store.screenState.keyFeedback = live.screenState.keyFeedback
        return store
    }
}
