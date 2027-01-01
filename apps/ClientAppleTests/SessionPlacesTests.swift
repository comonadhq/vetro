import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@Suite("Places on the Session Screen")
struct SessionPlacesTests {
    enum Rule {
        case holdsTheButtons
        case leavesTheButtonsFree
        case isAButton
        case opensFromTheButton
        case takesTheirPlace
    }

    struct Row {
        let rule: Rule
        var comesWith: String?
    }

    static let rows: [String: Row] = [
        "picture": Row(rule: .holdsTheButtons),
        "trackpad": Row(rule: .holdsTheButtons),
        "keys": Row(rule: .leavesTheButtonsFree),
        "shortcutBar": Row(rule: .leavesTheButtonsFree),
        "splitDivider": Row(rule: .leavesTheButtonsFree),
        "answerPanel": Row(rule: .takesTheirPlace),
        "blockedPanel": Row(rule: .holdsTheButtons),
        "guideCard": Row(rule: .leavesTheButtonsFree),
        "message": Row(rule: .leavesTheButtonsFree),
        "speedCard": Row(rule: .leavesTheButtonsFree),
        "composition": Row(rule: .leavesTheButtonsFree),
        "passwordBar": Row(rule: .leavesTheButtonsFree),
        "firstHandle": Row(rule: .leavesTheButtonsFree),
        "secondHandle": Row(rule: .leavesTheButtonsFree),
        "keyboardSwap": Row(rule: .isAButton),
        "toolButton": Row(rule: .isAButton),
        "zoomPill": Row(rule: .leavesTheButtonsFree),
        "fitPill": Row(rule: .leavesTheButtonsFree),
        "openTools": Row(rule: .opensFromTheButton),
        "gamepad": Row(rule: .leavesTheButtonsFree),
        "microphoneBadge": Row(rule: .leavesTheButtonsFree)
    ]

    enum Keys: CaseIterable {
        case none
        case mac
        case device
    }

    struct Setup {
        let hasBar: Bool
        let isLeftHanded: Bool
        let canSwap: Bool
        let isSpeedCardOpen: Bool
        var hasGamepad = false
        var hasBadge = false

        static let devices = (0 ..< 8).map { bits in
            Setup(
                hasBar: false,
                isLeftHanded: bits & 1 != 0,
                canSwap: false,
                isSpeedCardOpen: false,
                hasGamepad: bits & 2 != 0,
                hasBadge: bits & 4 != 0
            )
        }.filter { $0.hasGamepad || $0.hasBadge }

        static let all = (0 ..< 16).map { bits in
            Setup(
                hasBar: bits & 1 != 0,
                isLeftHanded: bits & 2 != 0,
                canSwap: bits & 4 != 0,
                isSpeedCardOpen: bits & 8 != 0
            )
        }
    }

    struct Screen: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let size: CGSize
        let safeArea: EdgeInsets
        var isPad = false
        var keysHeight: CGFloat
        var crease: CGRect?
        var posture = DeviceHingePosture.unavailable
        var lowestMessage: CGFloat = 70

        func places(_ view: ScreenView, _ keys: Keys, _ setup: Setup) -> SessionPlaces {
            var snapshot = FoldGeometrySnapshot(
                containerSize: size,
                safeArea: safeArea,
                observation: FoldObservation(
                    hingePosture: posture,
                    hingeAngleDegrees: posture == .partiallyOpen ? 120 : nil,
                    divisionRegion: crease.map { FoldDivisionRegion(frame: $0, isActive: true) }
                ),
                view: view,
                isKeyboardShown: keys == .mac,
                isPad: isPad,
                showsShortcutBar: setup.hasBar,
                phoneKeyboardHeight: keys == .device ? keysHeight : nil,
                isLeftHanded: setup.isLeftHanded
            ).playing(hasGamepad: setup.hasGamepad)
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            if setup.hasBadge {
                snapshot.badgeRow = FoldGeometryAdapter.topRow(of: layout, snapshot: snapshot) + MicrophoneBadge.height
            }
            return SessionPlaces(
                layout: layout,
                snapshot: snapshot,
                canSwapKeyboard: setup.canSwap && keys != .none,
                isSpeedCardOpen: setup.isSpeedCardOpen,
                hasSpeedSentence: view == .full
            )
        }
    }

    @Test("Each part of the Session screen has a row, also a new one [control:session-places-table]")
    func eachPartHasARow() {
        let parts = Set(SessionSurface.allCases.map(\.rawValue) + SessionOverlay.allCases.map(\.rawValue))
        let present = Self.rows.filter { $0.value.comesWith == nil }.keys
        #expect(parts.subtracting(Self.rows.keys).isEmpty)
        #expect(parts.isSuperset(of: present))
    }

    @Test("No part covers the V button or the keyboard button [control:session-places-free]", arguments: screens)
    func noPartCoversTheButtons(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            let buttons = [SessionOverlay.toolButton, .keyboardSwap].compactMap { places.frame(of: $0) }
            let safe = safeFrame(of: screen)
            for button in buttons {
                #expect(safe.contains(button), "\(name): \(button)")
                #expect(!touchesTheFold(button, of: screen), "\(name): \(button)")
            }
            #expect(buttons.count < 2 || !buttons[0].intersects(buttons[1]), "\(name): \(buttons)")
            for frame in places.gamepad.map(frames) ?? [] {
                #expect(safe.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(name): \(frame)")
            }
            for (part, frames) in frames(in: places) {
                guard try #require(Self.rows[part]).rule == .leavesTheButtonsFree else {
                    continue
                }
                let covering = frames.filter { buttons.contains(where: $0.intersects) }
                #expect(covering.isEmpty, "\(name): \(part) \(covering) and \(buttons)")
            }
        }
    }

    @Test("A question takes the place of the V button and never lies over it [control:session-places-answer]")
    func questionTakesThePlaceOfTheButtons() throws {
        for screen in Self.screens {
            for (places, name) in setups(of: screen) {
                for isLargeText in [false, true] {
                    let answering = answering(places, isLargeText: isLargeText)
                    let badge = answering.frame(of: .microphoneBadge)
                    let shown = frames(in: answering).filter { !$0.frames.isEmpty && $0.part != "message" }.map(\.part)
                    let badgePart: Set = badge == nil ? [] : ["microphoneBadge"]
                    #expect(Set(shown) == badgePart.union(["picture", "answerPanel"]), "\(name): \(shown)")
                    #expect((badge != nil) == (places.snapshot.badgeRow > 0), "\(name)")
                    let isPictureFree = answering.panel?.coversPicture == false
                    let message = answering.frame(of: .message)
                    #expect((message != nil) == isPictureFree, "\(name)")
                    #expect(answering.buttons.isNull && answering.topRow == 0, "\(name)")
                    let panel = try #require(answering.frame(of: .answerPanel))
                    #expect(badge?.intersects(panel) != true, "\(name): \(panel)")
                    #expect(message.flatMap { badge?.intersects($0) } != true, "\(name)")
                    #expect(panel.width >= 280 && !touchesTheFold(panel, of: screen) || !isPictureFree)
                    if let message {
                        #expect(try #require(answering.frame(of: .picture)).contains(message), "\(name): \(message)")
                        #expect(message.width >= 200 && message.height >= 70, "\(name): \(message)")
                        #expect(!message.intersects(panel), "\(name): \(message) and \(panel)")
                    }
                }
            }
        }
    }

    private func answering(_ places: SessionPlaces, isLargeText: Bool) -> SessionPlaces {
        var snapshot = places.snapshot
        snapshot.badgeRow = snapshot.badgeRow > 0 ? MicrophoneBadge.height : 0
        return SessionPlaces(
            layout: places.layout,
            snapshot: snapshot,
            panel: FoldGeometryAdapter.approvalPlacement(
                for: places.layout, snapshot: snapshot, isLargeText: isLargeText
            ),
            panelKeepsMessages: true
        )
    }

    @Test("Each message and card keeps room for its text [control:session-places-room]", arguments: screens)
    func messagesKeepTheirRoom(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            let message = try #require(places.frame(of: .message))
            #expect(message.width >= 200 && message.height >= screen.lowestMessage, "\(name): \(message)")
            if let card = places.frame(of: .guideCard) {
                #expect(card.width >= 200 && card.height >= 50, "\(name): \(card)")
            }
            if let bubble = places.frame(of: .composition) {
                #expect(bubble.width >= 200, "\(name): \(bubble)")
                #expect(!touchesTheFold(bubble, of: screen), "\(name): \(bubble)")
            }
        }
    }

    @Test("A message leaves the other controls free [control:session-places-message]", arguments: screens)
    func messageLeavesTheControlsFree(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            let message = try #require(frames(in: places).first { $0.part == "message" }).frames
            let badge = places.frame(of: .microphoneBadge) ?? .null
            #expect(!message.contains(where: badge.intersects), "\(name): \(message) and \(badge)")
            let spot = places.messageSpot
            let shown = message.map { $0.divided(atDistance: spot.start, from: .minYEdge).remainder }
            let kept = ["keys", "shortcutBar", "splitDivider"] + (spot.isOnTrackpad ? [] : ["trackpad"])
            for (part, frames) in frames(in: places) where kept.contains(part) {
                let covered = frames.filter { shown.contains(where: $0.intersects) }
                let hasRoomAbove = covered.allSatisfy { $0.minY - message[0].minY >= 78 }
                #expect(covered.isEmpty || !spot.isOnTrackpad && !hasRoomAbove, "\(name): \(shown) and \(part)")
            }
        }
    }

    @Test(
        "The open tools stay on one side of the fold and inside the screen [control:session-places-tools]",
        arguments: screens
    )
    func openToolsStayOnOneSide(screen: Screen) {
        let safe = safeFrame(of: screen)
        for (places, name) in setups(of: screen) {
            let tools = places.toolList
            #expect(places.frame(of: .openTools) == tools)
            #expect(safe.contains(tools), "\(name): \(tools)")
            #expect(!touchesTheFold(tools, of: screen), "\(name): \(tools)")
            #expect(places.toolList.width >= 200 && places.toolList.height >= 60, "\(name): \(places.toolList)")
            #expect(places.frame(of: .toolButton)?.intersects(places.toolList) == false, "\(name)")
        }
    }

    @Test("Each handle stands free above its keys [control:session-places-handles]", arguments: screens)
    func handlesStandFree(screen: Screen) throws {
        for (places, name) in setups(of: screen) {
            let handles = [SessionOverlay.firstHandle, .secondHandle].compactMap { places.frame(of: $0) }
            let panels = places.layout.keyboard?.panels ?? []
            let hasRoom = screen.lowestMessage >= 70 && places.snapshot.badgeRow == 0 || !handles.isEmpty
            #expect(handles.count == (places.isSpeedCardOpen || !hasRoom ? 0 : panels.count), "\(name)")
            let bar = places.frame(of: .shortcutBar)
            for (handle, panel) in zip(handles, panels) {
                let edges = [panel.minY, bar?.minY, screen.crease.map { $0.minY - 6 }]
                #expect(edges.contains(handle.maxY), "\(name): \(handle)")
                #expect(handle.minX >= panel.minX && handle.maxX <= panel.maxX, "\(name): \(handle)")
                #expect(bar?.intersects(handle) != true, "\(name): \(handle)")
                #expect(places.frame(of: .splitDivider)?.intersects(handle) != true, "\(name): \(handle)")
                #expect(places.frame(of: .guideCard)?.intersects(handle) != true, "\(name): \(handle)")
                let message = try #require(places.frame(of: .message))
                #expect(!message.intersects(handle), "\(name): \(handle) and \(message)")
                #expect(!touchesTheFold(handle, of: screen), "\(name): \(handle)")
            }
        }
    }

    struct SetupName {
        let view: ScreenView
        let keys: Keys
        let setup: Setup
    }

    func setups(of screen: Screen) -> [(places: SessionPlaces, name: SetupName)] {
        ScreenView.allCases.flatMap { view in
            Keys.allCases.flatMap { keys in
                (Setup.all + Setup.devices).map { setup in
                    (screen.places(view, keys, setup), SetupName(view: view, keys: keys, setup: setup))
                }
            }
        }
    }

    private func frames(of gamepad: GamepadLayout) -> [CGRect] {
        gamepad.frames.values + [gamepad.topBarFrame, gamepad.movingBarFrame]
    }

    private func frames(in places: SessionPlaces) -> [(part: String, frames: [CGRect])] {
        SessionSurface.allCases.map { surface in
            let isKeys = surface == .keys
            return (
                surface.rawValue,
                isKeys && places.panel == nil ? places.layout.keyboard?.panels ?? [] : [places.frame(of: surface)]
                    .compactMap(\.self)
            )
        } + SessionOverlay.allCases.map { overlay in
            guard overlay != .gamepad else {
                return (overlay.rawValue, places.gamepad.map(frames) ?? [])
            }
            let frames = [places.frame(of: overlay)].compactMap(\.self)
            let side = overlay == .message ? FoldGeometryAdapter.widestBanner : .infinity
            return (overlay.rawValue, frames.map { $0.insetBy(dx: max(0, ($0.width - side) / 2), dy: 0) })
        }
    }
}

extension SessionPlacesTests {
    func safeFrame(of screen: Screen) -> CGRect {
        CGRect(
            x: screen.safeArea.leading,
            y: screen.safeArea.top,
            width: screen.size.width - screen.safeArea.leading - screen.safeArea.trailing,
            height: screen.size.height - screen.safeArea.top - screen.safeArea.bottom
        )
    }

    func touchesTheFold(_ frame: CGRect, of screen: Screen) -> Bool {
        screen.crease?.intersects(frame) == true
    }

    @Test("The label of a locked drag stays clear of the V button [control:session-places-drop-label]")
    func dropLabelLeavesTheButtons() throws {
        struct Picture: Hashable {
            let size: CGSize
            let buttons: CGRect
        }
        let pictures = try Set(Self.screens.flatMap { screen in
            try setups(of: screen).map { places, _ in
                let picture = try #require(places.frame(of: .picture))
                return Picture(
                    size: picture.size,
                    buttons: places.buttons.offsetBy(dx: -picture.minX, dy: -picture.minY)
                )
            }
        })
        for picture in pictures {
            let covering = points(in: picture.size, every: 48).first { point in
                let center = DropLabelPlace.center(
                    for: point,
                    width: 160,
                    in: picture.size,
                    clearOf: picture.buttons
                )
                return CGRect(
                    x: center.x - 80,
                    y: center.y - DropLabelPlace.height / 2,
                    width: 160,
                    height: DropLabelPlace.height
                ).intersects(picture.buttons)
            }
            #expect(covering == nil, "\(picture)")
        }
    }

    private func points(in size: CGSize, every step: CGFloat) -> [CGPoint] {
        stride(from: 0, through: size.width, by: step).flatMap { x in
            stride(from: 0, through: size.height, by: step).map { CGPoint(x: x, y: $0) }
        }
    }

    @Test("The password bar stays visible, clear of the buttons and fold across screens", arguments: screens)
    func passwordBarStaysClearOfButtonsAndFold(screen: Screen) throws {
        for (basePlaces, name) in setups(of: screen) {
            for isExpanded in [false, true] {
                var places = basePlaces
                places.isPasswordBarOpen = true
                places.isPasswordBarExpanded = isExpanded
                let bar = try #require(places.frame(of: .passwordBar))
                #expect(bar.height == PasswordInputBarPlace.dockHeight(isExpanded: isExpanded), "\(name): \(bar)")
                #expect(bar.width >= PasswordInputBarPlace.minFieldWidth, "\(name): \(bar)")
                #expect(!touchesTheFold(bar, of: screen), "\(name): \(bar)")
                for button in [SessionOverlay.toolButton, .keyboardSwap].compactMap({ places.frame(of: $0) }) {
                    #expect(!bar.intersects(button), "\(name): \(bar) and \(button)")
                }
            }
        }
    }

    static let screens: [Screen] = phones + pads + folds + smallest

    private static let phones: [Screen] = [
        (CGSize(width: 375, height: 667), 20, 0, 260, 206),
        (CGSize(width: 393, height: 852), 59, 34, 335, 206),
        (CGSize(width: 402, height: 874), 62, 34, 335, 210),
        (CGSize(width: 440, height: 956), 62, 34, 346, 218)
    ].flatMap { size, top, bottom, upright, side in
        [
            Screen(
                testDescription: "iPhone \(Int(size.width)) x \(Int(size.height))",
                size: size,
                safeArea: EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0),
                keysHeight: upright
            ),
            Screen(
                testDescription: "iPhone \(Int(size.width)) x \(Int(size.height)) on its side",
                size: CGSize(width: size.height, height: size.width),
                safeArea: bottom == 0
                    ? EdgeInsets()
                    : EdgeInsets(top: 0, leading: top, bottom: 21, trailing: top),
                keysHeight: side
            )
        ]
    }

    private static let pads: [Screen] = [
        (CGSize(width: 744, height: 1133), 320), (CGSize(width: 1133, height: 744), 400),
        (CGSize(width: 834, height: 1210), 330), (CGSize(width: 1210, height: 834), 410),
        (CGSize(width: 1032, height: 1376), 350), (CGSize(width: 1376, height: 1032), 440),
        (CGSize(width: 400, height: 600), 330), (CGSize(width: 400, height: 600), 400),
        (CGSize(width: 400, height: 834), 410), (CGSize(width: 597, height: 834), 410)
    ].map { size, keysHeight in
        Screen(
            testDescription: "iPad window \(Int(size.width)) x \(Int(size.height)), keys \(Int(keysHeight))",
            size: size,
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            keysHeight: keysHeight
        )
    }

    private static let folds: [Screen] = [
        Screen(
            testDescription: "closed fold",
            size: CGSize(width: 466, height: 678),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            keysHeight: 300
        ),
        Screen(
            testDescription: "open like a laptop",
            size: CGSize(width: 780, height: 744),
            safeArea: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0),
            keysHeight: 320,
            crease: CGRect(x: 0, y: 360, width: 780, height: 24),
            posture: .partiallyOpen
        ),
        Screen(
            testDescription: "tall, open like a laptop",
            size: CGSize(width: 669, height: 951),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            keysHeight: 335,
            crease: CGRect(x: 0, y: 465, width: 669, height: 21),
            posture: .partiallyOpen
        ),
        Screen(
            testDescription: "open like a book",
            size: CGSize(width: 780, height: 744),
            safeArea: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0),
            keysHeight: 320,
            crease: CGRect(x: 378, y: 0, width: 24, height: 744),
            posture: .fullyOpen
        )
    ]

    private static let smallest: [Screen] = [
        Screen(
            testDescription: "iPhone 320 x 693 with larger text",
            size: CGSize(width: 320, height: 693),
            safeArea: EdgeInsets(top: 48, leading: 0, bottom: 28, trailing: 0),
            keysHeight: 290
        ),
        Screen(
            testDescription: "iPhone 320 x 693 with larger text on its side",
            size: CGSize(width: 693, height: 320),
            safeArea: EdgeInsets(top: 0, leading: 48, bottom: 17, trailing: 48),
            keysHeight: 168,
            lowestMessage: 50
        ),
        Screen(
            testDescription: "iPad window 400 x 400",
            size: CGSize(width: 400, height: 400),
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            keysHeight: 200,
            lowestMessage: 50
        )
    ]
}
