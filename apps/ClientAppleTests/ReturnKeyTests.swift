import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The Return Key on the First Screen of an iPad", .timeLimit(.minutes(1)))
@MainActor
struct ReturnKeyTests {
    @Test("The key command of Return opens the shown Mac, but not from the search or a page [control:ipad-return]")
    func returnOpensTheShownMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 1032, height: 1376)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                isPadOverride: true,
                observesHardwareInput: false
            ))
            root.traitOverrides.horizontalSizeClass = .regular
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await phone.wait("Return for Connect") { ReturnKey.all(below: root).count == 1 }

            store.showMac(phone.laptop)
            let search = try #require(searchField(in: window))
            #expect(search.becomeFirstResponder())
            try await phone.wait("no Return in the search") {
                ReturnKey.all(below: root).isEmpty && !isInTransition(search)
            }
            search.resignFirstResponder()
            try await phone.wait("Return after the search") {
                ReturnKey.all(below: root).count == 1 && !isInTransition(search)
            }

            store.openPage = .settings
            try await phone.wait("no Return below Settings") { ReturnKey.all(below: root).isEmpty }
            store.openPage = nil
            try await phone.wait("Return after Settings") { ReturnKey.all(below: root).count == 1 }

            phone.shelf.holdNext()
            #expect(store.pendingConnectAttempt == nil)
            try #require(ReturnKey.all(below: root).first).press()
            try await phone.wait("the connection") {
                store.pendingConnectAttempt?.hostPublicKeyHex == phone.laptop.publicKeyHex
            }
        }
        await phone.stop()
    }
}

@MainActor
func searchField(in view: UIView) -> UISearchTextField? {
    view as? UISearchTextField ?? view.subviews.lazy.compactMap(searchField).first
}

@MainActor
func isInTransition(_ view: UIView) -> Bool {
    sequence(first: view as UIResponder, next: \.next).contains {
        ($0 as? UIViewController)?.transitionCoordinator != nil
    }
}

@MainActor
private struct ReturnKey {
    let owner: UIViewController
    let command: UIKeyCommand

    static func all(below controller: UIViewController) -> [Self] {
        (controller.keyCommands ?? [])
            .filter { $0.input == "\r" && $0.modifierFlags.isEmpty }
            .map { Self(owner: controller, command: $0) }
            + controller.children.flatMap(all)
    }

    func press() throws {
        let action = try #require(command.action)
        let target = try #require(owner.target(forAction: action, withSender: command) as? NSObject)
        target.perform(action, with: command)
    }
}
