import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@Suite("Left-Handed Controls")
@MainActor
struct LeftHandedControlsTests {
    struct Screen: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let size: CGSize
        var view = ScreenView.split
        var isPad = false
        var keyboardHeight: CGFloat?
        var crease: CGRect?

        func snapshot(isLeftHanded: Bool) -> FoldGeometrySnapshot {
            FoldGeometrySnapshot(
                containerSize: size,
                safeArea: size.width > size.height && !isPad
                    ? EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62)
                    : EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0),
                observation: FoldObservation(
                    hingePosture: crease == nil ? .unavailable : .partiallyOpen,
                    hingeAngleDegrees: crease == nil ? nil : 120,
                    divisionRegion: crease.map { FoldDivisionRegion(frame: $0, isActive: true) }
                ),
                view: view,
                isKeyboardShown: keyboardHeight == nil,
                isPad: isPad,
                phoneKeyboardHeight: keyboardHeight,
                isLeftHanded: isLeftHanded
            )
        }
    }

    nonisolated static let screens = [
        Screen(testDescription: "phone, Split", size: CGSize(width: 402, height: 874)),
        Screen(testDescription: "phone, Full", size: CGSize(width: 402, height: 874), view: .full),
        Screen(testDescription: "phone on its side", size: CGSize(width: 874, height: 402), view: .full),
        Screen(testDescription: "phone keyboard", size: CGSize(width: 402, height: 874), keyboardHeight: 335),
        Screen(testDescription: "iPad", size: CGSize(width: 1210, height: 834), isPad: true),
        Screen(testDescription: "iPad, Full", size: CGSize(width: 1210, height: 834), view: .full, isPad: true),
        Screen(
            testDescription: "iPad keyboard",
            size: CGSize(width: 1210, height: 834),
            isPad: true,
            keyboardHeight: 400
        ),
        Screen(
            testDescription: "open like a laptop",
            size: CGSize(width: 780, height: 744),
            crease: CGRect(x: 0, y: 360, width: 780, height: 24)
        ),
        Screen(
            testDescription: "open like a laptop, phone keyboard",
            size: CGSize(width: 780, height: 744),
            keyboardHeight: 320,
            crease: CGRect(x: 0, y: 360, width: 780, height: 24)
        )
    ]

    @Test("The V button goes to the mirrored place in each form [control:left-hand-mirror]", arguments: screens)
    func buttonIsMirrored(screen: Screen) {
        let (right, left) = (screen.snapshot(isLeftHanded: false), screen.snapshot(isLeftHanded: true))
        let layout = FoldGeometryAdapter.computeLayout(for: right)
        #expect(FoldGeometryAdapter.computeLayout(for: left) == layout)
        let rightButton = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: right)
        let leftButton = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: left)
        let middle = (layout.pose == .full ? layout.videoFrame : layout.trackpadFrame ?? layout.videoFrame).midX
        #expect(abs((rightButton.x + leftButton.x) / 2 - middle) < 0.01)
        #expect(leftButton.y == rightButton.y)
        #expect(leftButton.x <= middle)
        let leftList = FoldGeometryAdapter.toolListFrame(for: leftButton, snapshot: left)
        let rightList = FoldGeometryAdapter.toolListFrame(for: rightButton, snapshot: right)
        #expect(leftList.size == rightList.size)
        let cards = [right, left].map {
            FoldGeometryAdapter.guideCardInsets(in: layout, snapshot: $0, hasSwapButton: true)
        }
        #expect(cards[0].trailing - cards[0].leading == (layout.trackpadFrame == nil ? 0 : 64))
        #expect(cards[1].leading == cards[0].trailing && cards[1].trailing == cards[0].leading)
    }

    @Test("The list of tools stays in the safe area and at the V button [control:left-hand-list]", arguments: screens)
    func listStaysInTheSafeArea(screen: Screen) {
        let snapshot = screen.snapshot(isLeftHanded: true)
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
        let list = FoldGeometryAdapter.toolListFrame(for: button, snapshot: snapshot)
        let half = FoldGeometryAdapter.toolButtonSize / 2
        #expect(list.minX >= snapshot.safeArea.leading)
        #expect(list.maxX <= snapshot.containerSize.width - snapshot.safeArea.trailing)
        #expect(list.minX == button.x - half || list.minX == button.x + half + FoldGeometryAdapter.toolListGap)
        #expect(!list.intersects(CGRect(x: button.x - half, y: button.y - half, width: 2 * half, height: 2 * half)))
        #expect(list.width >= 160)
    }

    @Test("The microphone changes its side, and no key is lost [control:left-hand-microphone]", arguments: [
        MacKeyboardView.Arrangement.block, .halves, .joined, .row, .sides
    ])
    func microphoneChangesItsSide(arrangement: MacKeyboardView.Arrangement) throws {
        for layer in [MacKeyboardView.Layer.base, .function] {
            let right = MacKeyboardView.layout(arrangement, layer: layer)
            let left = MacKeyboardView.layout(arrangement, layer: layer, isLeftHanded: true)
            #expect(ids(left).sorted() == ids(right).sorted())
            for (rightRow, leftRow) in zip(right.flatMap(\.rows), left.flatMap(\.rows)) {
                let widths = [rightRow, leftRow].map { row in row.reduce(CGFloat(0)) { $0 + $1.span } }
                #expect(widths[0] == widths[1])
            }
            guard let place = ids(right).firstIndex(of: "dictation") else {
                #expect(left == right)
                continue
            }
            let leftPlace = try #require(ids(left).firstIndex(of: "dictation"))
            if arrangement == .halves {
                #expect(right[0].rows.flatMap(\.self).contains { $0.role == .dictation })
                #expect(left[1].rows.flatMap(\.self).contains { $0.role == .dictation })
            } else {
                #expect(leftPlace == place + 1)
            }
        }
    }

    private func ids(_ sections: [MacKeyboardView.Section]) -> [String] {
        sections.flatMap(\.rows).flatMap(\.self).map(\.id)
    }

    @Test("The open composition is clear of the V button on both sides [control:left-hand-composition]", arguments: [
        true, false
    ])
    func compositionIsClearOfTheButton(isLeftHanded: Bool) throws {
        for screen in Self.screens where screen.keyboardHeight != nil {
            let snapshot = screen.snapshot(isLeftHanded: isLeftHanded)
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
            let bubble = try #require(SessionPlaces(layout: layout, snapshot: snapshot).frame(of: .composition))
            let half = FoldGeometryAdapter.toolButtonSize / 2
            #expect(isLeftHanded ? bubble.minX >= button.x + half : bubble.maxX <= button.x - half)
            #expect(bubble.minX >= 0 && bubble.maxX <= screen.size.width)
        }
    }

    @Test("The choice returns after a restart, and it is off at first [control:left-hand-saved]")
    func choiceReturns() async throws {
        let suite = "vetro.test.left-hand.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        #expect(!store.isLeftHanded)
        store.setLeftHanded(true)
        store.setTrackingSpeed(TrackingSpeed(step: 2))
        await store.disconnect(reason: "test complete")

        let next = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        #expect(next.isLeftHanded)
        #expect(next.trackingSpeed.step == 2)
        await next.disconnect(reason: "test complete")
    }
}
