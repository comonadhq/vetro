import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
@testable import VetroClient

extension SessionPlacesTests {
    @Test("The panel of a blocked Mac replaces the controls [control:blocked-panel-places]", arguments: screens)
    func blockedPanelTakesThePlaceOfTheControls(screen: Screen) throws {
        for (open, name) in setups(of: screen) where open.snapshot.phoneKeyboardHeight == nil {
            for reason in [InputBlockReason.screenLocked, .viewOnly] {
                let places = open.blocked(by: reason)
                let place = try #require(places.blockedPlace)
                let button = try #require(places.frame(of: .toolButton))
                #expect(places.frame(of: .blockedPanel) == place.frame, "\(name)")
                #expect(safeFrame(of: screen).insetBy(dx: -0.5, dy: -0.5).contains(place.content), "\(name): \(place)")
                #expect(place.frame.contains(place.content), "\(name): \(place)")
                #expect(!touchesTheFold(place.content, of: screen), "\(name): \(place)")
                #expect(place.content.width >= 200 && place.content.height >= 90, "\(name): \(place)")
                let column = place.content.insetBy(dx: max(0, (place.content.width - 420) / 2), dy: 0)
                #expect(!(place.isPage ? column : place.content).intersects(button), "\(name): \(place) and \(button)")
                if open.layout.pose != .full {
                    #expect(places.frame(of: .picture) == open.frame(of: .picture), "\(name)")
                }
                let controls: [SessionSurface] = [.trackpad, .keys, .shortcutBar, .splitDivider]
                #expect(controls.allSatisfy { places.frame(of: $0) == nil }, "\(name)")
                #expect(places.frame(of: .guideCard) == nil && places.gamepad == nil, "\(name)")
                #expect(places.pillRow == nil, "\(name)")
            }
        }
    }

    @Test("A message leaves the panel of a blocked Mac free [control:blocked-panel-message]", arguments: screens)
    func messageLeavesTheBlockedPanelFree(screen: Screen) throws {
        for (open, name) in setups(of: screen) where open.snapshot.phoneKeyboardHeight == nil {
            let places = open.blocked(by: .screenLocked)
            let message = try #require(places.frame(of: .message))
            let panel = try #require(places.frame(of: .blockedPanel))
            #expect(!message.intersects(panel), "\(name): \(message) and \(panel)")
            #expect(message.width >= 200 && message.height >= 50, "\(name): \(message)")
        }
    }

    @Test("Only View-Only keeps the zoom pill, clear of the words [control:blocked-panel-zoom]")
    func onlyViewOnlyKeepsTheZoomPill() throws {
        for screen in Self.screens {
            for (open, name) in setups(of: screen) where open.snapshot.phoneKeyboardHeight == nil {
                #expect(open.blocked(by: .screenLocked).frame(of: .zoomPill) == nil, "\(name)")
                let places = open.blocked(by: .viewOnly)
                guard let pill = places.frame(of: .zoomPill) else {
                    continue
                }
                let place = try #require(places.blockedPlace)
                let column = place.content.insetBy(dx: max(0, (place.content.width - 420) / 2), dy: 0)
                #expect(!pill.intersects(place.isPage ? column : place.content), "\(name): \(pill) and \(place)")
                #expect(places.frame(of: .toolButton)?.intersects(pill) == false, "\(name): \(pill)")
            }
        }
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        let setup = Setup(hasBar: true, isLeftHanded: false, canSwap: true, isSpeedCardOpen: false)
        for view in ScreenView.allCases {
            #expect(phone.places(view, .mac, setup).blocked(by: .viewOnly).frame(of: .zoomPill) != nil, "\(view)")
        }
    }
}
