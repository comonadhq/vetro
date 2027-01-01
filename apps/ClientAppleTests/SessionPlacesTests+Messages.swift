import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension SessionPlacesTests {
    @Test("A message starts at the top of the trackpad, beside V [control:message-spot]", arguments: screens)
    func messageStartsOnTheTrackpad(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            let spot = places.messageSpot
            guard spot.isOnTrackpad else {
                let picture = try #require(places.frame(of: .picture))
                #expect(spot.start == 0 && picture.insetBy(dx: -0.5, dy: -0.5).contains(spot.area), "\(name): \(spot)")
                continue
            }
            let trackpad = try #require(places.frame(of: .trackpad))
            let shown = spot.area.divided(atDistance: spot.start, from: .minYEdge).remainder
            #expect(trackpad.contains(shown), "\(name): \(shown) in \(trackpad)")
            #expect(spot.start == 0 || places.layout.pose == .split, "\(name): \(spot)")
            #expect(!shown.intersects(places.buttons), "\(name): \(shown) and \(places.buttons)")
            #expect(!touchesTheFold(spot.area, of: screen), "\(name): \(spot)")
        }
    }

    @Test("The picture keeps the messages while the trackpad has another use [control:message-spot-picture]")
    func anotherUseKeepsTheMessagesOnThePicture() throws {
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        let setup = Setup(hasBar: true, isLeftHanded: false, canSwap: true, isSpeedCardOpen: false)
        let plain = phone.places(.split, .mac, setup)
        #expect(plain.messageSpot.isOnTrackpad)
        #expect(plain.messageSpot.area.minY < plain.layout.videoFrame.maxY)

        let pose: [(SessionPlaces, String)] = [
            (phone.places(.split, .device, setup), "the phone keyboard"),
            (phone.places(.full, .none, setup), "Full"),
            (phone.places(.split, .mac, setup, isSpeedCardOpen: true), "the speed card"),
            (phone.places(.split, .none, setup, hasGamepad: true), "the gamepad"),
            (plain.blocked(by: .screenLocked), "a blocked Mac")
        ]
        for (places, name) in pose {
            #expect(!places.messageSpot.isOnTrackpad, "\(name)")
        }
    }

    @Test("The strip of a finger step never grows over its place on the picture [control:message-spot-finger]")
    func fingerStepKeepsThePictureFree() {
        for screen in Self.screens {
            for (plain, name) in setups(of: screen) {
                var places = plain
                places.keepsPictureFree = true
                let spot = places.messageSpot
                #expect(!spot.isOnTrackpad || spot.start == 0, "\(name): \(spot)")
                #expect(!spot.isOnTrackpad || !spot.area.intersects(places.layout.videoFrame), "\(name): \(spot)")
            }
        }
    }

    @Test("A message on the trackpad and the zoom pill stand side by side only when both fit [control:message-pill]")
    func messageHasItsRoom() {
        for screen in Self.screens {
            for (plain, name) in setups(of: screen) {
                for height in [SessionPlaces.shortestGuideCard, SessionPlaces.tallMessage, .infinity] {
                    var places = plain
                    places.messageHeight = height
                    let spot = places.messageSpot
                    guard spot.isOnTrackpad else {
                        continue
                    }
                    #expect(places.hasMessageOnTrackpad, "\(name)")
                    guard let row = places.pillRow else {
                        continue
                    }
                    #expect(height < .infinity, "\(name)")
                    #expect(spot.area.maxY <= row.minY && row.minY - spot.top >= height, "\(name): \(spot), \(row)")
                }
            }
        }
    }

    @Test("A message that fits starts at its place, and a taller one grows up [control:message-start]", arguments: [
        (60, 90), (110, 90), (150, 50), (200, 0), (260, 0)
    ] as [(CGFloat, CGFloat)])
    func messageGrowsUp(height: CGFloat, top: CGFloat) {
        #expect(MessageStart.top(of: height, in: 200, start: 90, isLow: false) == top)
        #expect(MessageStart.top(of: height, in: 200, start: 0, isLow: false) == 0)
        #expect(MessageStart.top(of: height, in: 200, start: 90, isLow: true) == max(0, 200 - height))
    }
}

private extension SessionPlacesTests.Screen {
    func places(
        _ view: ScreenView,
        _ keys: SessionPlacesTests.Keys,
        _ setup: SessionPlacesTests.Setup,
        isSpeedCardOpen: Bool = false,
        hasGamepad: Bool = false
    ) -> SessionPlaces {
        places(view, keys, SessionPlacesTests.Setup(
            hasBar: setup.hasBar,
            isLeftHanded: setup.isLeftHanded,
            canSwap: setup.canSwap,
            isSpeedCardOpen: isSpeedCardOpen,
            hasGamepad: hasGamepad
        ))
    }
}
