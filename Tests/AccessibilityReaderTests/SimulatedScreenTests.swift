import ApplicationServices
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("The Screen of the iPhone Simulator")
struct SimulatedScreenTests {
    private static let point = GlobalPointerPoint(x: 10, y: 20)

    @Test("The first element above the point with the screen role gives the screen [control:sim-screen-found]")
    func screenIsTheNearestElementWithTheRole() throws {
        let screen = try SurfaceRect(x: 100, y: 50, width: 400, height: 800)
        let outer = try SurfaceRect(x: 0, y: 0, width: 900, height: 900)
        let tree = FakeScreenTree(levels: [
            .init(subrole: nil, frame: outer),
            .init(subrole: "AXTextGroup", frame: outer),
            .init(subrole: "iOSContentGroup", frame: screen),
            .init(subrole: "iOSContentGroup", frame: outer)
        ])
        #expect(try SimulatedScreen(port: tree).place(of: Self.point, in: 42) == .screen(screen))
        #expect(try SimulatedScreen(port: tree).place(of: Self.point, in: 43) == .outside)
    }

    @Test(
        "Another part, no element, no answer and a loop of parents are different [control:sim-screen-missing]"
    )
    func missingScreenHasItsReason() throws {
        let frame = try SurfaceRect(x: 0, y: 0, width: 1, height: 1)
        let plain = FakeScreenTree.Level(subrole: nil, frame: frame)
        func place(_ tree: FakeScreenTree) throws -> PlaceInApp {
            try SimulatedScreen(port: tree).place(of: Self.point, in: 42)
        }
        #expect(try place(FakeScreenTree(levels: [plain, plain])) == .otherPart)
        #expect(try place(FakeScreenTree(levels: [])) == .outside)
        #expect(try place(FakeScreenTree(levels: [plain], isLoop: true)) == .otherPart)
        #expect(throws: AccessibilityFailure.noAnswer) {
            _ = try place(FakeScreenTree(levels: [plain], failure: .noAnswer))
        }
    }
}

private struct FakeScreenTree: ScreenElementPort {
    struct Level {
        let subrole: String?
        let frame: SurfaceRect
    }

    var levels: [Level]
    var failure: AccessibilityFailure?
    var isLoop = false

    private func element(_ level: Int) -> AccessibilityElement {
        AccessibilityElement(AXUIElementCreateApplication(200_000 + Int32(level)))
    }

    private func level(of element: AccessibilityElement) -> Int {
        levels.indices.first { self.element($0) == element } ?? levels.count
    }

    func element(at _: GlobalPointerPoint, of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        processID == 42 && !levels.isEmpty ? element(0) : nil
    }

    func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        let next = isLoop ? 0 : level(of: element) + 1
        return next < levels.count ? self.element(next) : nil
    }

    func subrole(of element: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        if let failure {
            throw failure
        }
        return levels[level(of: element)].subrole
    }

    func frame(of element: AccessibilityElement) throws(AccessibilityFailure) -> SurfaceRect? {
        levels[level(of: element)].frame
    }
}
