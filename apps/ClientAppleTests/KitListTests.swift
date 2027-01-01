import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Kit List", .enabled(if: FullRun.isOn))
struct KitListTests {
    @Test(
        "Edit Shortcut Bar has one row height and the spacing of the other pages [control:shortcut-editor-spacing]",
        arguments: [(402, 370), (874, 600)] as [(CGFloat, CGFloat)]
    )
    func shortcutEditorSpacing(width: CGFloat, card: CGFloat) async throws {
        let safari = try FrontmostAppBundleID("com.apple.Safari")
        let page = try await measure(ShortcutEditorSheetView(store: makeStore(), app: safari), width: width)
        let picker = try #require(page.picker)
        let keys = try #require(page.rows[1])
        let newKeys = try #require(page.rows[2])

        #expect(keys.count == 5)
        #expect(Set((keys + newKeys).map(\.size)) == [CGSize(width: card, height: 52)])
        #expect(picker.minY == 8)
        #expect((27 ... 29).contains(keys[0].minY - picker.maxY))
        #expect((79 ... 81).contains(newKeys[0].minY - keys[4].maxY))
    }

    @Test("Device Groups has the spacing of the other pages [control:device-groups-spacing]")
    func deviceGroupsSpacing() async throws {
        let store = makeStore()
        store.deviceGroups = [DeviceGroup(id: "office", name: "Office", createdAtUnixSeconds: 1)]
        let sheet = KitSheet(verbatimTitle: "Device Groups", onClose: {}, content: {
            DeviceGroupsPageView(store: store)
        })
        let page = try await measure(sheet, width: 874)
        let groups = try #require(page.rows[0])
        let newGroup = try #require(page.rows[1])

        #expect(Set((groups + newGroup).map(\.size)) == [CGSize(width: 600, height: 52)])
        #expect((35 ... 37).contains(groups[0].minY))
        #expect((79 ... 81).contains(newGroup[0].minY - groups[0].maxY))
    }

    private struct MeasuredPage {
        let picker: CGRect?
        let rows: [Int: [CGRect]]
    }

    private func measure(_ page: some View, width: CGFloat) async throws -> MeasuredPage {
        let bounds = CGRect(x: 0, y: 0, width: width, height: 1600)
        return try await TestWindowLease.withWindow(frame: bounds) { window in
            window.rootViewController = UIHostingController(rootView: page.environment(\.dynamicTypeSize, .large))
            window.makeKeyAndVisible()
            var rows: [IndexPath: CGRect] = [:]
            try await waitForClientCondition(timeout: .seconds(8), label: "each row at its place") {
                window.layoutIfNeeded()
                let before = rows
                rows = rowFrames(in: window)
                return !rows.isEmpty && rows == before
            }
            let list = try #require(firstSubview(ofType: UICollectionView.self, in: window))
            let picker = firstSubview(ofType: UISegmentedControl.self, in: list)
            return MeasuredPage(
                picker: picker.map { frame(of: $0, in: list) },
                rows: Dictionary(grouping: rows.sorted { $0.key < $1.key }, by: \.key.section)
                    .mapValues { $0.map(\.value) }
            )
        }
    }

    private func rowFrames(in window: UIWindow) -> [IndexPath: CGRect] {
        guard let list = firstSubview(ofType: UICollectionView.self, in: window) else {
            return [:]
        }
        let paths = list.indexPathsForVisibleItems
        let count = (0 ..< list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) }
        guard paths.count == count else {
            return [:]
        }
        return paths.reduce(into: [:]) { frames, path in
            frames[path] = list.cellForItem(at: path).map { frame(of: $0, in: list) }
        }
    }

    private func frame(of view: UIView, in list: UICollectionView) -> CGRect {
        let frame = view.convert(view.bounds, to: list).offsetBy(dx: 0, dy: -list.bounds.minY)
        return CGRect(
            x: frame.minX.rounded(),
            y: frame.minY.rounded(),
            width: frame.width.rounded(),
            height: frame.height.rounded()
        )
    }

    private func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
        if let match = root as? T {
            return match
        }
        for child in root.subviews {
            if let match = firstSubview(ofType: type, in: child) {
                return match
            }
        }
        return nil
    }

    private func makeStore() -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil
        )
    }
}
