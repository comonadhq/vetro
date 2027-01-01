import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension SessionPlacesTests {
    private static let others: [SessionOverlay] = [
        .toolButton, .keyboardSwap, .firstHandle, .secondHandle, .microphoneBadge
    ]

    @Test("The zoom pill stands free on one side of the fold [control:session-places-zoom-pill]", arguments: screens)
    func zoomPillStandsFree(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            guard let pill = places.frame(of: .zoomPill) else {
                #expect(places.pillRow == nil, "\(name)")
                continue
            }
            let row = try #require(places.pillRow)
            #expect(pill.size == CGSize(width: 54, height: 44), "\(name): \(pill)")
            #expect(row.contains(pill), "\(name): \(row) and \(pill)")
            #expect(safeFrame(of: screen).contains(row), "\(name): \(row)")
            #expect(!touchesTheFold(row, of: screen), "\(name): \(row)")
            #expect(try #require(places.frame(of: .picture)).union(places.layout.controlArea ?? .null).contains(row))
            let parts = parts(beside: places)
            #expect(!parts.contains(where: pill.intersects), "\(name): \(pill) and \(parts)")
            let message = try #require(places.frame(of: .message))
            let shown = message.insetBy(dx: max(0, (message.width - FoldGeometryAdapter.widestBanner) / 2), dy: 0)
            #expect(!shown.intersects(pill), "\(name): \(shown) and \(pill)")
            let button = try #require(places.frame(of: .toolButton))
            #expect(places.snapshot.isLeftHanded == (pill.minX == row.minX) || row.width == 54, "\(name)")
            #expect(abs(pill.midY - button.midY) < 40 || pill.minY > button.maxY, "\(name): \(pill) and \(button)")
        }
    }

    private func parts(beside places: SessionPlaces) -> [CGRect] {
        Self.others.compactMap { places.frame(of: $0) }
            + [places.frame(of: .shortcutBar), places.frame(of: .splitDivider)].compactMap(\.self)
            + (places.layout.keyboard?.panels ?? [])
    }

    @Test("An upright phone shows the zoom pill with each view and keyboard [control:session-places-pill-shown]")
    func uprightPhoneAlwaysShowsThePill() throws {
        for screen in Self.screens where !screen.isPad && screen.crease == nil && screen.size.height > 800 {
            for (places, name) in setups(of: screen) where !places.isSpeedCardOpen && !places.snapshot.hasGamepad {
                #expect(places.frame(of: .zoomPill) != nil, "\(screen) \(name)")
            }
        }
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        let setup = Setup(hasBar: true, isLeftHanded: false, canSwap: true, isSpeedCardOpen: false)
        let frames = Keys.allCases.map { phone.places(.split, $0, setup).frame(of: .zoomPill) }
        #expect(frames == [780, 454, 433].map { CGRect(x: 276, y: $0, width: 54, height: 44) })
        #expect(phone.places(.split, .mac, setup).pillRow == CGRect(x: 12, y: 454, width: 318, height: 44))
    }

    @Test("Each part that needs the lower edge takes the place of the pills [control:session-places-pill-hides]")
    func openPartsHideThePills() throws {
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        let plain = phone.places(
            .split, .device, Setup(hasBar: true, isLeftHanded: false, canSwap: true, isSpeedCardOpen: false)
        )
        #expect(plain.pillRow != nil)
        let changes: [(inout SessionPlaces) -> Void] = [
            { $0.isSpeedCardOpen = true },
            { $0.isComposing = true },
            { $0.isPasswordBarOpen = true },
            { $0.panel = ApprovalPlacement(picture: .zero, panel: .zero) }
        ]
        for change in changes {
            var places = plain
            change(&places)
            #expect(places.pillRow == nil && places.frame(of: .zoomPill) == nil)
        }
        #expect(phone.places(.split, .none, .gamepad).pillRow == nil)
    }

    @Test("The fit pill stands beside the zoom pill and clear of a message [control:session-places-fit-pill]")
    func fitPillStandsFree() throws {
        for screen in Self.screens {
            for (plain, name) in setups(of: screen) {
                #expect(plain.frame(of: .fitPill) == nil, "\(name)")
                var places = plain
                places.hasFitPill = true
                guard let pill = places.frame(of: .fitPill) else {
                    #expect(places.pillRow == plain.pillRow, "\(name)")
                    #expect(places.pillRow.map { $0.width < 182 } ?? true, "\(screen) \(name)")
                    continue
                }
                let zoom = try #require(places.frame(of: .zoomPill))
                #expect(try #require(places.pillRow).contains(pill), "\(name): \(pill)")
                #expect(pill.height == 44 && pill.width >= 120, "\(name): \(pill)")
                let parts = parts(beside: places)
                #expect(![pill, zoom].contains { parts.contains(where: $0.intersects) }, "\(name): \(pill), \(parts)")
                let gap = places.snapshot.isLeftHanded ? pill.minX - zoom.maxX : zoom.minX - pill.maxX
                #expect(abs(gap - FoldGeometryAdapter.toolListGap) < 0.01, "\(name): \(pill) and \(zoom)")
                let message = try #require(places.frame(of: .message))
                let shown = message.insetBy(dx: max(0, (message.width - FoldGeometryAdapter.widestBanner) / 2), dy: 0)
                #expect(!shown.intersects(pill), "\(name): \(shown) and \(pill)")
            }
        }
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        for isLeftHanded in [false, true] {
            let setup = Setup(hasBar: true, isLeftHanded: isLeftHanded, canSwap: true, isSpeedCardOpen: false)
            var places = phone.places(.split, .mac, setup)
            places.hasFitPill = true
            #expect(places.frame(of: .fitPill)?.width == 256)
            #expect(places.pillRow?.minY == 440)
        }
    }

    @Test("A guide card and the zoom pill share the trackpad only when both fit [control:zoom-pill-guide]")
    func guideCardHasItsRoom() throws {
        for screen in Self.screens {
            for (plain, name) in setups(of: screen) where !plain.isSpeedCardOpen {
                for height in [SessionPlaces.shortestGuideCard, .infinity] {
                    var places = plain
                    places.guideCardHeight = height
                    guard let card = places.frame(of: .guideCard) else {
                        #expect(places.pillRow == plain.pillRow, "\(name)")
                        continue
                    }
                    guard let row = places.pillRow else {
                        #expect(card == plain.frame(of: .guideCard), "\(name)")
                        continue
                    }
                    #expect(height < .infinity && card.height >= height, "\(name): \(card)")
                    #expect(!card.intersects(row), "\(name): \(card) and \(row)")
                }
            }
        }
        let phone = try #require(Self.screens.first { $0.size == CGSize(width: 402, height: 874) })
        let setup = Setup(hasBar: true, isLeftHanded: false, canSwap: false, isSpeedCardOpen: false)
        var places = phone.places(.split, .mac, setup)
        places.guideCardHeight = SessionPlaces.shortestGuideCard
        #expect(places.frame(of: .zoomPill) != nil)
    }
}

private extension SessionPlacesTests.Setup {
    static let gamepad = Self(
        hasBar: false,
        isLeftHanded: false,
        canSwap: false,
        isSpeedCardOpen: false,
        hasGamepad: true
    )
}
