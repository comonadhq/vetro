import Observation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

struct OpeningMoment {
    let milliseconds: Int
    let isInSearch: Bool
    let isPad: Bool

    static let worst = Self(milliseconds: 300, isInSearch: true, isPad: true)
    static let all = [
        worst,
        Self(milliseconds: 0, isInSearch: true, isPad: true),
        Self(milliseconds: 80, isInSearch: true, isPad: false),
        Self(milliseconds: 300, isInSearch: false, isPad: false)
    ]

    static func opened(isPad: Bool) -> Self {
        Self(milliseconds: 0, isInSearch: false, isPad: isPad)
    }
}

@MainActor
@Observable
private final class UpperPage {
    let store: WorkspaceStore
    var isOpen = false

    init(store: WorkspaceStore) {
        self.store = store
    }
}

private struct PageUnderAnUpperPage: View {
    @Bindable var upper: UpperPage

    var body: some View {
        Color.clear.sheet(isPresented: $upper.isOpen) {
            GestureGuideSheetView(store: upper.store) { upper.isOpen = false }
        }
    }
}

@Suite("A page that is not wanted any more while it opens", .timeLimit(.minutes(2)))
@MainActor
struct OpeningPageTests {
    enum Page: CaseIterable {
        case settings, photos

        @MainActor
        func open(in store: WorkspaceStore) {
            switch self {
            case .settings: store.openPage = .settings
            case .photos: store.productivity.photos.isSheetPresented = true
            }
        }
    }

    @Test(
        "App Lock closes a page that still opens [control:lock-closes-opening-page]",
        arguments: FullRun.isOn ? Page.allCases : [.settings], FullRun.isOn ? OpeningMoment.all : [.worst]
    )
    func lockClosesAnOpeningPage(page: Page, at moment: OpeningMoment) async throws {
        try await withOpeningPage(page, at: moment) { store, root in
            lock(store)
            try await expectNoPage(over: root)
        }
    }

    @Test(
        "App Lock closes a page that opens over Settings [control:lock-closes-upper-page]",
        arguments: [
            OpeningMoment(milliseconds: 300, isInSearch: false, isPad: true),
            OpeningMoment(milliseconds: 0, isInSearch: false, isPad: true),
            OpeningMoment(milliseconds: 80, isInSearch: false, isPad: false)
        ].prefix(FullRun.isOn ? 3 : 1)
    )
    func lockClosesAnUpperPage(at moment: OpeningMoment) async throws {
        try await withOpeningPage(.settings, at: .opened(isPad: moment.isPad)) { store, root in
            try await waitForClientCondition(label: "the open page") {
                root.presentedViewController?.isBeingPresented == false
            }
            let settings = try #require(root.presentedViewController)
            let upper = UpperPage(store: store)
            let host = UIHostingController(rootView: PageUnderAnUpperPage(upper: upper))
            settings.addChild(host)
            settings.view.addSubview(host.view)
            host.didMove(toParent: settings)
            settings.view.layoutIfNeeded()

            upper.isOpen = true
            try await Task.sleep(for: .milliseconds(moment.milliseconds))
            #expect(moment.milliseconds == 0 || settings.presentedViewController != nil)
            lock(store)
            try await expectNoPage(over: root)
        }
    }

    private func lock(_ store: WorkspaceStore) {
        store.faceIDLockController.enableLock()
        _ = store.applyScenePhaseChangeSynchronously(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)
    }

    @Test(
        "A page closes while it still opens, and it opens again [control:opening-page-closes]",
        arguments: FullRun.isOn ? OpeningMoment.all : [.worst]
    )
    func anOpeningPageCloses(at moment: OpeningMoment) async throws {
        try await withOpeningPage(.settings, at: moment) { store, root in
            store.openPage = nil
            try await expectNoPage(over: root)
            store.openPage = .settings
            try await waitForClientCondition(timeout: .seconds(5), label: "the page again") {
                root.presentedViewController?.isBeingPresented == false
            }
        }
    }

    enum Absence: CaseIterable {
        case background, longInterruption
    }

    @Test(
        "After the unlock, Settings is open again at its place [control:lock-page-returns]",
        arguments: Absence.allCases
    )
    func pageReturnsAfterTheUnlock(absence: Absence) async throws {
        let clock = InterruptionClock()
        let checks = ScriptedCheckPort([.cancelled, .authenticated, .cancelled, .authenticated])
        let lock = privacyLock(port: checks, clock: clock, isOn: false)
        let store = try await privacyStore(with: lock)
        let frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        try await TestWindowLease.withWindow(frame: frame, animationSpeed: 10) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store, observesHardwareInput: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            store.shownFunction = .privacyLevel
            store.openPage = .settings
            try await waitForClientCondition(timeout: .seconds(8), label: "the Privacy page") {
                root.presentedViewController?.isBeingPresented == false
            }
            store.leftPages.settings = .privacy

            #expect(lock.enableLock())
            try await leaveAndReturn(absence, store: store, clock: clock, root: root)
            try await waitForClientCondition(timeout: .seconds(8), label: "the page again") {
                root.presentedViewController?.isBeingPresented == false
            }
            #expect(store.openPage == .settings)
            let page = try #require(root.presentedViewController)
            try await Task.sleep(for: .milliseconds(50))
            let text = try recognizedText(in: page.view)
            #expect(text.contains("Privacy") && text.contains("Strict"), "\(text)")

            store.openPage = nil
            try await waitForClientCondition(timeout: .seconds(8), label: "the page closes") {
                root.presentedViewController == nil && store.leftPages == LeftPages()
            }
            try await leaveAndReturn(absence, store: store, clock: clock, root: root)
            try await expectNoPage(over: root)
        }
    }

    private func leaveAndReturn(
        _ absence: Absence,
        store: WorkspaceStore,
        clock: InterruptionClock,
        root: UIViewController
    ) async throws {
        let locks = store.faceIDLockController.lockGeneration
        await store.handleScenePhaseChange(.inactive)
        switch absence {
        case .background: await store.handleScenePhaseChange(.background)
        case .longInterruption: clock.pass(.seconds(61))
        }
        let returning = store.applyScenePhaseChangeSynchronously(.active)
        #expect(store.faceIDLockController.lockGeneration == locks + 1)
        #expect(store.faceIDLockController.isLocked)
        try await waitForClientCondition(timeout: .seconds(8), label: "no page behind the lock") {
            root.presentedViewController == nil
        }
        await returning?.value
        try await waitForClientCondition(label: "the unlock") {
            if store.faceIDLockController.isLocked { await store.unlockWithFaceID() } else { true }
        }
    }

    private func expectNoPage(over root: UIViewController) async throws {
        let quiet = Duration.milliseconds(400)
        var lastPage = ContinuousClock.now
        try await waitForClientCondition(timeout: .seconds(8), label: "no page over the first screen") {
            if root.presentedViewController != nil { lastPage = .now }
            return lastPage.duration(to: .now) > quiet
        }
    }

    private func withOpeningPage(
        _ page: Page,
        at moment: OpeningMoment,
        _ body: @MainActor (WorkspaceStore, UIViewController) async throws -> Void
    ) async throws {
        let phone = try await SessionPhone.start()
        let size = moment.isPad ? CGSize(width: 1032, height: 1376) : CGSize(width: 440, height: 956)
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            let screen = WorkspaceRootView(
                store: phone.store,
                isPadOverride: moment.isPad,
                observesHardwareInput: false
            )
            let root = UIHostingController(rootView: screen)
            root.traitOverrides.horizontalSizeClass = moment.isPad ? .regular : .compact
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await phone.wait("the search") { searchField(in: window) != nil }
            if moment.isInSearch {
                #expect(searchField(in: window)?.becomeFirstResponder() == true)
            }
            page.open(in: phone.store)
            try await Task.sleep(for: .milliseconds(moment.milliseconds))
            try await body(phone.store, root)
        }
        await phone.stop()
    }
}
