import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Workspace Status Banners", .serialized, .timeLimit(.minutes(1)))
struct WorkspaceBannerLayoutTests {
    @Test("A banner stays at its place and clear of every control [control:banner-clear-of-controls]", arguments: [
        ScreenView.split, .full
    ])
    func bannerStaysClearOfControls(view: ScreenView) async throws {
        let measured = try await measure(
            view: view,
            observation: .unavailable,
            size: CGSize(width: 402, height: 874),
            isKeyboardShown: view == .split
        )
        let place = view == .split ? measured.trackpadFrame : measured.videoFrame
        #expect(place.insetBy(dx: -1, dy: -1).contains(measured.statusBannerFrame))
        #expect(!measured.statusBannerFrame.intersects(measured.toolButtonFrame))
        #expect(!measured.statusBannerFrame.intersects(measured.keyboardFrame))
    }

    enum PictureMessage: CaseIterable {
        case passwordField
        case prompt
        case unknownDisplay

        @MainActor
        func show(in store: WorkspaceStore) {
            store.productivity.dictationState = .idle
            switch self {
            case .passwordField: store.handleIncomingInputBlock(.passwordField)
            case .prompt: store.handleIncomingMacPrompt(.password)
            case .unknownDisplay: store.displayFocusState.surfaceNoticeBanner = "Display state sync timed out."
            }
        }
    }

    @Test(
        "In Split, a message leaves the whole picture free [control:message-picture-free]",
        arguments: [CGSize(width: 402, height: 874), CGSize(width: 375, height: 667)],
        PictureMessage.allCases
    )
    func messageLeavesThePictureFree(size: CGSize, message: PictureMessage) async throws {
        for hasBar in [true, false] {
            let measured = try await measure(view: .split, observation: .unavailable, size: size) { store in
                store.setShortcutBarVisible(hasBar)
                message.show(in: store)
            }
            let banner = measured.statusBannerFrame
            #expect(measured.trackpadFrame.insetBy(dx: -1, dy: -1).contains(banner), "\(hasBar): \(measured)")
            #expect(!measured.videoFrame.intersects(banner), "\(hasBar): \(measured)")
        }
    }

    @Test("The strip of a step for the finger covers no button and no key [control:ask-strip-clear]")
    func fingerStripStaysClear() async throws {
        let frame = try PictureFrame(x: 20000, y: 9000, width: 9000, height: 5000)
        let target = try AskTarget(name: "Delete", kind: .button, frame: frame, isInWebPage: false)
        for size in [
            CGSize(width: 402, height: 874),
            CGSize(width: 874, height: 402),
            CGSize(width: 1210, height: 834)
        ] {
            for isKeyboardShown in [true, false] {
                let measured = try await measure(
                    view: .full,
                    observation: .unavailable,
                    size: size,
                    isKeyboardShown: isKeyboardShown
                ) { store in
                    store.ask.id = UUID()
                    store.ask.state = .ended(.forYourFinger(target, isFoundByAI: true))
                }
                #expect(!measured.statusBannerFrame.intersects(measured.toolButtonFrame), "\(size)")
                #expect(!isKeyboardShown || measured.keyboardFrame.height > 0, "\(size)")
                #expect(!measured.statusBannerFrame.intersects(measured.keyboardFrame), "\(size)")
            }
        }
    }

    @Test(
        "At the largest text, the strip leaves the place for the finger free [control:ask-strip-place]",
        arguments: [CGSize(width: 402, height: 874), CGSize(width: 375, height: 667)],
        [UInt16(6000), 45000]
    )
    func fingerStripLeavesItsPlaceFree(size: CGSize, y: UInt16) async throws {
        let frame = try PictureFrame(x: 20000, y: y, width: 9000, height: 5000)
        let target = try AskTarget(name: "Delete", kind: .button, frame: frame, isInWebPage: false)
        let measured = try await measure(
            view: .split,
            observation: .unavailable,
            size: size,
            textSize: .accessibility5
        ) { store in
            store.productivity.dictationState = .idle
            store.ask.id = UUID()
            store.ask.state = .ended(.forYourFinger(target, isFoundByAI: false))
        }
        let picture = measured.videoFrame
        let place = PredictedCursorState()
            .containerRect(of: frame.unitRect, in: picture.size, videoSize: .zero)
            .offsetBy(dx: picture.minX, dy: picture.minY)
        #expect(picture.contains(place), "\(picture) and \(place)")
        #expect(!measured.statusBannerFrame.intersects(place), "\(measured.statusBannerFrame) and \(place)")
    }

    @Test("Messages that go on below their area end softly, and the last one ends sharp [control:message-soft-edge]")
    func messagesThatGoOnEndSoftly() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        try store.applyApprovalControl(.approvalRequest(.sample()))
        store.macUnlockState.noticeMessage = WorkspaceStore.macUnlockNotice(for: .refusedBiometryFailed)
        store.macUnlockState.isFailureNotice = true
        let ground = [255, 0, 255]
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 200)) { window in
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = UIHostingController(
                rootView: ZStack {
                    Color(red: 1, green: 0, blue: 1)
                    WorkspaceStatusBannersOverlay(store: store)
                }
                .ignoresSafeArea()
                .environment(\.dynamicTypeSize, .accessibility5)
            )
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the messages") { window.firstScrollView != nil }
            let scroll = try #require(window.firstScrollView)
            try await waitForClientCondition(label: "a long list") { scroll.lowestOffset > 60 }
            try await Task.sleep(for: .milliseconds(300))
            let more = try RenderedPixels(window)
            #expect(more.difference(from: ground, x: 22, y: 160) > 200)
            #expect(more.difference(from: ground, x: 22, y: 198) < 60)

            scroll.setContentOffset(CGPoint(x: 0, y: scroll.lowestOffset), animated: false)
            try await Task.sleep(for: .milliseconds(300))
            let end = try RenderedPixels(window)
            #expect(end.difference(from: ground, x: 22, y: 186) > 200)
        }
    }

    @Test("A banner stays in one pane of an open fold [control:banner-clear-of-crease]")
    func bannerStaysClearOfCrease() async throws {
        let crease = CGRect(x: 338, y: 0, width: 24, height: 420)
        let measured = try await measure(
            view: .split,
            observation: FoldObservation(
                hingePosture: .fullyOpen,
                hingeAngleDegrees: 180,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
            ),
            size: CGSize(width: 700, height: 420)
        )
        #expect(!measured.statusBannerFrame.intersects(crease))
        #expect(measured.trackpadFrame.insetBy(dx: -1, dy: -1).contains(measured.statusBannerFrame))
    }

    @Test(
        "Each button of a message has 44 points, and a long text uses more lines [control:banner-target]",
        arguments: DynamicTypeSize.allCases
    )
    func bannerButtonHasAFullTarget(size: DynamicTypeSize) {
        let button = UIHostingController(rootView: KitBannerButton(title: "Stop") {}.dynamicTypeSize(size))
        let fit = button.sizeThatFits(in: CGSize(width: 300, height: 1000))
        #expect(min(fit.width, fit.height) >= 44)

        func height(_ text: String) -> CGFloat {
            UIHostingController(rootView: KitBanner {
                KitBannerSymbol(systemImage: "lock.fill")
            } message: {
                Text(verbatim: text)
            } actions: {
                KitBannerButton(title: "Unlock") {}
            }.dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 402, height: 4000)).height
        }
        #expect(height(String(repeating: "The Mac is locked. ", count: 9)) > height("The Mac is locked."))
    }

    @Test(
        "The buttons go below a text of three lines and stay beside a short one [control:banner-buttons-below]",
        arguments: [
            ("The clipboard takes images up to 16 MB and 50 megapixels.", true),
            ("Sending holiday.mov (40%)", false),
            ("The Mac is locked. Unlock it.", false)
        ]
    )
    func buttonsGoBelowALongText(text: String, isBelow: Bool) {
        func height(buttons: [LocalizedStringResource]) -> CGFloat {
            UIHostingController(rootView: KitBanner {
                KitBannerSymbol(systemImage: "doc.on.clipboard")
            } message: {
                Text(verbatim: text)
            } actions: {
                ForEach(buttons.indices, id: \.self) { KitBannerButton(title: buttons[$0]) {} }
            }).sizeThatFits(in: CGSize(width: 402, height: 4000)).height
        }
        let withButtons = height(buttons: isBelow ? ["Send as File", "Dismiss"] : ["Dismiss"])
        #expect(withButtons == height(buttons: []) + (isBelow ? 44 : 0))
    }

    @Test(
        "A long dictation keeps its message small and at its place [control:banner-dictation-limit]",
        arguments: [DynamicTypeSize.large, .accessibility5]
    )
    func longDictationStaysSmall(textSize: DynamicTypeSize) async throws {
        func frames(sentences count: Int) async throws -> WorkspaceMeasuredFrames {
            try await measure(
                view: .split,
                observation: .unavailable,
                size: CGSize(width: 402, height: 874),
                dictation: String(repeating: "Testing dictation with many words. ", count: count),
                textSize: textSize
            )
        }
        let long = try await frames(sentences: 12)
        let short = try await frames(sentences: 4)
        #expect(long.videoFrame.union(long.trackpadFrame).insetBy(dx: -1, dy: -1).contains(long.statusBannerFrame))
        #expect(textSize.isAccessibilitySize || !long.videoFrame.intersects(long.statusBannerFrame))
        #expect(abs(long.statusBannerFrame.height - short.statusBannerFrame.height) < 1)
    }

    private func measure(
        view: ScreenView,
        observation: FoldObservation,
        size: CGSize,
        isKeyboardShown: Bool = true,
        dictation: String = "Testing dictation",
        textSize: DynamicTypeSize = .large,
        prepare: (WorkspaceStore) -> Void = { _ in }
    ) async throws -> WorkspaceMeasuredFrames {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: view, isKeyboardShown: isKeyboardShown))
        store.productivity.dictationState = .listening(volatileText: dictation)
        prepare(store)
        return try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                foldObservationOverride: observation,
                observesHardwareInput: false,
                onMeasuredFramesChange: { measured = $0 }
            ).dynamicTypeSize(textSize))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await waitUntil {
                window.layoutIfNeeded()
                return measured.statusBannerFrame.height > 20
                    && measured.toolButtonFrame.width > 40
                    && measured.videoFrame.width > 100
            }
            return measured
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "The layout did not settle")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
