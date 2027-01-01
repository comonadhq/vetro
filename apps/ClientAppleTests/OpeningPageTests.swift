import Observation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

struct OpeningMoment {
    let milliseconds: Int
    let isInSearch: Bool
    let isPad: Bool

    static let all = [
        Self(milliseconds: 0, isInSearch: true, isPad: true),
        Self(milliseconds: 80, isInSearch: true, isPad: false),
        Self(milliseconds: 300, isInSearch: true, isPad: true),
        Self(milliseconds: 300, isInSearch: false, isPad: false)
    ]

    static func settled(isPad: Bool) -> Self {
        Self(milliseconds: 1000, isInSearch: false, isPad: isPad)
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
        arguments: Page.allCases, OpeningMoment.all
    )
    func lockClosesAnOpeningPage(page: Page, at moment: OpeningMoment) async throws {
        try await withOpeningPage(page, at: moment) { store, root in
            lock(store)
            try await expectNoPage(over: root)
        }
    }

    @Test("App Lock closes a page that opens over Settings [control:lock-closes-upper-page]", arguments: [
        OpeningMoment(milliseconds: 0, isInSearch: false, isPad: true),
        OpeningMoment(milliseconds: 80, isInSearch: false, isPad: false),
        OpeningMoment(milliseconds: 300, isInSearch: false, isPad: true)
    ])
    func lockClosesAnUpperPage(at moment: OpeningMoment) async throws {
        try await withOpeningPage(.settings, at: OpeningMoment.settled(isPad: moment.isPad)) { store, root in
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
        arguments: OpeningMoment.all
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

    private func expectNoPage(over root: UIViewController) async throws {
        try await Task.sleep(for: .milliseconds(1500))
        try await waitForClientCondition(timeout: .seconds(3), label: "no page over the first screen") {
            root.presentedViewController == nil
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
