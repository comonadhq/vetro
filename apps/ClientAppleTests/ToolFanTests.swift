import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("The V menu", .serialized, .timeLimit(.minutes(1)))
struct ToolFanTests {
    struct Room: Sendable, CustomTestStringConvertible {
        let screen: CGSize
        let safeArea: EdgeInsets
        var size = DynamicTypeSize.large
        var showsEachTool = false

        var testDescription: String {
            "\(Int(screen.width)) x \(Int(screen.height)) \(size)"
        }
    }

    nonisolated static let smallest = CGSize(width: 375, height: 667)
    nonisolated static let upright = EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0)

    @Test(
        "One view is selected, and only the other one changes the screen [control:fan-options]",
        arguments: ScreenView.allCases, [true, false]
    )
    func oneViewIsSelected(view: ScreenView, canSplit: Bool) {
        let facts = FunctionFacts(isConnected: true, canSplit: canSplit)
        let setup = ScreenSetup(model: .touch, view: view, isKeyboardShown: true)
        let views = facts.viewOptions(in: setup)
        let isSplit = view == .split && canSplit
        #expect(views.map(\.id) == ["split", "full"])
        #expect(views.map(\.isSelected) == [isSplit, !isSplit])
        #expect(views.map(\.tool) == (isSplit ? [nil, .split] : [.split, nil]))
        #expect(views.map(\.block) == [canSplit ? nil : .noRoomToSplit, nil])

        let fingers = facts.fingerOptions(in: setup)
        #expect(fingers.map(\.isSelected) == [false, true])
        #expect(fingers.map(\.tool) == [.pointer, .touch])
        #expect(fingers.allSatisfy { $0.block == nil })
    }

    nonisolated static let rooms = [
        Room(screen: smallest, safeArea: upright, size: .accessibility5),
        Room(screen: smallest, safeArea: upright),
        Room(
            screen: CGSize(width: 874, height: 402),
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            showsEachTool: true
        ),
        Room(screen: CGSize(width: 667, height: 375), safeArea: EdgeInsets(), showsEachTool: true)
    ]

    @Test(
        "End Session shows with no scroll in each room [control:fan-end-visible]",
        arguments: FullRun.isOn ? rooms : Array(rooms.prefix(1))
    )
    func endSessionShows(room: Room) async throws {
        let snapshot = FoldGeometrySnapshot(
            containerSize: room.screen,
            safeArea: room.safeArea,
            view: .full,
            isKeyboardShown: false
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
        let list = FoldGeometryAdapter.toolListFrame(for: button, snapshot: snapshot)
        let fan = ToolFanView(
            setup: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false),
            isOverPicture: true,
            facts: FunctionFacts(isConnected: true, canSplit: FoldGeometryAdapter.canSplit(snapshot)),
            blocked: nil,
            macLine: "Studio Mac · Connected on this network",
            listFrame: list.offsetBy(dx: -button.x, dy: -button.y),
            isOpen: .constant(true),
            onSelect: { _ in },
            onEnd: {},
            keyboardChoice: KeyboardChoice(target: .phone, isPad: false) {},
            speak: {}
        )
        .position(button)
        .ignoresSafeArea()
        .environment(\.dynamicTypeSize, room.size)

        let lines = try await recognizeRenderedLines(in: fan, size: room.screen, style: .light)

        let end = lines.filter { $0.text.contains("End Session") }
        #expect(!end.isEmpty, "\(lines.map(\.text))")
        #expect(end.allSatisfy { (list.minY ... list.maxY).contains($0.midYFromTop * room.screen.height) }, "\(end)")
        let text = lines.map(\.text).joined(separator: " ")
        for tool in ["Touch", "Dictation", "Commands", "Windows", "This Mac"] where room.showsEachTool {
            #expect(text.contains(tool), "\(tool) in \(text)")
        }
    }
}
