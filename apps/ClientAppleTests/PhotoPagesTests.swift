import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Photos and a panel for an answer", .serialized, .timeLimit(.minutes(1)))
struct PhotoPagesTests {
    @Test(
        "Review hides the photo page, and it comes back with its list [control:client-photos-review]",
        arguments: FullRun.isOn ? PhotoPlace.allCases : [.freeUpSpace]
    )
    func photosComeBackAfterTheAnswer(place: PhotoPlace) async throws {
        let phone = try await PhotoPhone.start(answers: [.needsSpace(3_200_000_000)])
        let (store, request) = try (phone.store, ApprovalRequest.sample())
        try await TestWindowLease.withWindow(frame: .phoneWindow, animationSpeed: 10) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store, observesHardwareInput: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            store.applyApprovalControl(.approvalRequest(request))
            if place == .behindThePanel {
                store.openApproval(request.id)
            }
            await store.sendPhotos([SamplePhoto("Boat", files: ["Boat.HEIC": Data([1])])])
            if place == .freeUpSpace {
                await store.freeUpSpaceForFiles()
                #expect(store.activeCareSheet == .freeUpSpace)
            }
            if place != .behindThePanel {
                try await waitForClientCondition(label: "the page") { root.presentedViewController != nil }
                store.openApproval(request.id, closingPages: true)
            }
            try await waitForClientCondition(timeout: .seconds(5), label: "only the panel") {
                store.activeCareSheet == nil && root.presentedViewController == nil
            }
            try await Task.sleep(for: .milliseconds(150))
            #expect(root.presentedViewController == nil)
            #expect(store.productivity.photos.needsSpace)

            store.leaveApproval(request.id)
            try await waitForClientCondition(timeout: .seconds(5), label: "the photo page") {
                root.presentedViewController != nil
            }
            #expect(store.productivity.photos.isSheetPresented)
            await store.tryPhotosAgain()
            #expect(store.productivity.photos.rows.map(\.state) == [.saved])
            store.closePhotos()
        }
        await phone.end()
    }
}

enum PhotoPlace: CaseIterable {
    case freeUpSpace
    case photoPage
    case behindThePanel
}
