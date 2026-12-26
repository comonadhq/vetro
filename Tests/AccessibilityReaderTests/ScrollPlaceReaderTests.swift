import ApplicationServices
import Synchronization
import Testing
@testable import AccessibilityReader

@Suite("Only a Map Keeps the Phases of a Scroll")
struct ScrollPlaceReaderTests {
    @Test("A picture with no list and no web page around it is a map [control:scroll-map-table]", arguments: [
        ("Maps", ["AXImage", "AXGroup", "AXGroup", "AXGroup", "AXWindow", "AXApplication"], true),
        ("a Catalyst map", ["AXImage", "AXGroup", "AXGroup", "AXWindow", "AXApplication"], true),
        ("an AppKit map", ["AXImage", "AXWindow", "AXApplication"], true),
        ("a SwiftUI map", ["AXImage", "AXGroup", "AXWindow", "AXApplication"], true),
        ("a Catalyst list", ["AXGroup", "AXWindow", "AXApplication"], false),
        ("Freeform", ["AXScrollArea", "AXSplitGroup", "AXWindow", "AXApplication"], false),
        ("a text", ["AXTextArea", "AXScrollArea", "AXWindow", "AXApplication"], false),
        ("a web page", ["AXStaticText", "AXGroup", "AXWebArea", "AXScrollArea", "AXWindow", "AXApplication"], false),
        ("a picture in a web page", ["AXImage", "AXGroup", "AXWebArea", "AXGroup", "AXWindow", "AXApplication"], false),
        ("a picture in a list", ["AXImage", "AXGroup", "AXList", "AXScrollArea", "AXWindow", "AXApplication"], false),
        ("nothing", [], false)
    ])
    func tableGivesTheMaps(name _: String, roles: [String], isMap: Bool) async {
        #expect(MapRule.isMap(roles) == isMap)
        #expect(await ScrollPlaceReader(port: FakeRoles(roles)).isMap(at: .zero) == isMap)
    }

    @Test("The reader stops at the first part that decides, and an error or a loop is no map [control:scroll-map-cost]")
    func readerStopsEarly() async {
        for (port, reads) in [
            (FakeRoles(["AXGroup", "AXWindow", "AXApplication"]), 1),
            (FakeRoles(["AXImage", "AXScrollArea", "AXWindow"]), 2),
            (FakeRoles(["AXImage", "AXGroup"], failsAt: 1), 2),
            (FakeRoles(["AXImage", "AXGroup"], isLoop: true), MapRule.maxLevels)
        ] {
            #expect(await !ScrollPlaceReader(port: port).isMap(at: .zero))
            #expect(port.reads == reads)
        }
    }

    @Test("Vetro never asks its own windows, and its badge hides nothing [control:point-kind-own-window]")
    func ownWindowsAreNotAsked() {
        let point = CGPoint(x: 50, y: 50)
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let own = ListedWindow(ownerPID: 1, layer: 0, bounds: area)
        let badge = ListedWindow(ownerPID: 1, layer: 25, bounds: area)
        let app = ListedWindow(ownerPID: 2, layer: 0, bounds: area)
        let elsewhere = ListedWindow(ownerPID: 1, layer: 0, bounds: area.offsetBy(dx: 200, dy: 0))
        for (windows, owner) in [
            ([app], PointOwner.anyApp), ([elsewhere, app], .anyApp), ([], .anyApp), ([own, app], .ownApp),
            ([app, own], .app(2)), ([badge, app], .app(2)), ([badge, own, app], .ownApp), ([badge], .ownApp)
        ] {
            #expect(PointOwner.owner(at: point, in: windows, ownPID: 1) == owner)
        }
        #expect(PointOwner.ofWindow(ownerPID: 1, ownPID: 1) == .ownApp)
        #expect(PointOwner.ofWindow(ownerPID: 2, ownPID: 1) == .app(2))
    }

    @Test("A point under a black window belongs to the app below it [control:black-point-owner]")
    func pointUnderABlackWindow() {
        let point = CGPoint(x: 5, y: 5)
        func window(_ owner: Int32, layer: Int = 0) -> ListedWindow {
            ListedWindow(ownerPID: owner, layer: layer, bounds: CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let cases: [([ListedWindow], PointOwner)] = [
            ([window(9, layer: 1000), window(2)], .app(2)),
            ([window(9, layer: 1000), window(1, layer: 25), window(2)], .app(2)),
            ([window(9, layer: 1000), window(1)], .ownApp),
            ([window(9, layer: 1000)], .ownApp),
            ([window(2)], .anyApp)
        ]
        for (windows, owner) in cases {
            #expect(PointOwner.owner(at: point, in: windows, ownPID: 1, leavingOut: { $0 == 9 }) == owner)
        }
    }
}

private final class FakeRoles: ScrollPlacePort {
    private let roles: [String]
    private let elements: [AccessibilityElement]
    private let failsAt: Int?
    private let isLoop: Bool
    private let count = Mutex(0)

    var reads: Int {
        count.withLock { $0 }
    }

    init(_ roles: [String], failsAt: Int? = nil, isLoop: Bool = false) {
        self.roles = roles
        elements = roles.indices.map { AccessibilityElement(AXUIElementCreateApplication(pid_t(9000 + $0))) }
        self.failsAt = failsAt
        self.isLoop = isLoop
    }

    func element(at _: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        elements.first
    }

    func role(of element: AccessibilityElement) throws(AccessibilityFailure) -> PointRole {
        count.withLock { $0 += 1 }
        guard let level = elements.firstIndex(of: element), level != failsAt else {
            throw .noAnswer
        }
        let next = level + 1 < elements.count ? elements[level + 1] : isLoop ? elements[0] : nil
        return PointRole(role: roles[level], parent: next)
    }
}
