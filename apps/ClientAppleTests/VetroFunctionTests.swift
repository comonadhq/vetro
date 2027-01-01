import CoreProtocol
import Foundation
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("The list of the Vetro functions", .serialized)
struct VetroFunctionTests {
    private static let studio = mac(
        "Studio Mac",
        key: "a",
        endpoints: ["cf://studio.example.com"],
        wake: ["00:11:22:33:44:55"]
    )
    private static let laptop = mac("MacBook Pro", key: "b", endpoints: ["lan://192.168.1.31:47800"])

    @Test("Each function has one place in the interface [control:function-one-home]")
    func eachFunctionHasOnePlace() throws {
        let audit = try FunctionHomeAudit.load(from: Self.folder("ClientApple/UI"))
        #expect(audit.problems.isEmpty, "\(audit.problems.joined(separator: "\n"))")
        #expect(audit.functionIDs.values.sorted() == VetroFunction.all.map(\.id).sorted())

        let secondHome = audit.adding("FunctionRow(.wakeMac) {}", to: "LobbyExtra.swift")
        #expect(secondHome.problems == ["wakeMac has 2 homes: [\"LobbyExtra.swift\", \"MacDetailsSections.swift\"]"])
        let secondStart = audit.adding("Task { await store.wakeHost(host) }", to: "WorkspaceLobbyView.swift")
        #expect(secondStart.problems == [
            "wakeHost( starts in [\"MacDetailsSections.swift\", \"WorkspaceLobbyView.swift\"]"
        ])
        let noHome = audit.adding("static let teleport = VetroFunction(", to: "VetroFunction.swift")
        #expect(noHome.problems == ["teleport has 0 homes: []", "teleport has no start call"])
        let noTiles = audit.replacing("store.macAction(of:", with: "find(", in: "MacPanelView.swift")
        #expect(noTiles.problems == ["store.macAction(of: starts in []"])
        let otherPage = audit
            .replacing(".home(.appearance)", with: "", in: "SettingsSheetView.swift")
            .adding("list.home(.appearance)", to: "PrivacySettingsView.swift")
        #expect(otherPage.problems == ["appearance is in PrivacySettingsView.swift, not in \(Self.appearance)"])
    }

    @Test(
        "A search by the name of a function gives the function first [control:function-search-home]",
        arguments: [FunctionFacts(), FunctionFacts(isConnected: true)]
    )
    func searchFindsEachFunction(facts: FunctionFacts) {
        let macs = [Self.studio, Self.laptop]
        func found(_ query: String) -> [String] {
            FunctionResults(query: query, macs: macs, facts: facts).all.map(\.id)
        }
        for function in VetroFunction.all where function != .switchMac || facts.isConnected {
            #expect(found(String(localized: function.title)).first == function.id)
        }
        #expect(found("switch mac").contains("switchMac") == facts.isConnected)
        #expect(found("face") == ["privacyLevel", "appLock"])
        #expect(Set(found("  LOCK mac ")) == ["lockMac", "unlockMac"])
        #expect(found("privacy policy") == ["legalTexts"])
        #expect(found("terms of use") == ["legalTexts"])
        #expect(found("audio") == ["macAudio"])
        #expect(found("open apps") == ["resources"])
        #expect(found("quit app") == ["resources"])
        #expect(found("zzz").isEmpty)
        #expect(found("   ").isEmpty)
    }

    @Test("A search with an old name still finds the clipboard functions [control:clipboard-old-names]")
    func oldNamesFindTheClipboard() {
        func found(_ query: String) -> [String] {
            FunctionResults(query: query, macs: [], facts: FunctionFacts(isConnected: true)).all.map(\.id)
        }
        #expect(found("Clipboard Sync").contains("clipboardSync"))
        #expect(found("Send Clipboard").contains("sendClipboard"))
        #expect(Set(found("clipboard")) == ["clipboardSync", "sendClipboard"])
    }

    @Test("The results have three parts, and a full name comes first [control:function-search-order]")
    func resultsHaveThreeParts() {
        func parts(_ query: String, macs: [PairedHostRecord] = [Self.laptop]) -> [[String]] {
            let found = FunctionResults(query: query, macs: macs, facts: FunctionFacts())
            return [found.now, found.inSession, found.blocked].map { $0.map(\.id) }
        }
        #expect(parts("touch") == [["touch", "startFinger", "startOfMac", "privacyLevel", "appLock"], [], []])
        #expect(parts("touc") == [["startFinger", "startOfMac", "privacyLevel", "appLock"], ["touch"], []])
        #expect(parts("touc", macs: []) == [["startFinger", "privacyLevel", "appLock"], [], ["touch"]])
        #expect(parts("wake") == [[], [], ["wakeMac"]])

        let mac = FunctionResults(query: "mac", macs: [Self.laptop], facts: FunctionFacts())
        #expect(mac.now.last?.function == .removeMac)
        #expect(parts("app")[1] == ["resources", "macUpdate", "removeApp"])
        let noPlan = FunctionResults(query: "app", macs: [Self.laptop], facts: FunctionFacts(hasPlan: false))
        #expect(noPlan.blocked.suffix(4).map(\.id) == ["pencil", "resources", "macUpdate", "removeApp"])
    }

    @Test("Each language gives each function its own name [control:function-names]")
    func namesAreUniqueInEachLanguage() {
        for language in StringCatalogTests.expectedLanguages {
            let names = VetroFunction.all.map { function in
                var title = function.title
                title.locale = Locale(identifier: language)
                return String(localized: title)
            }
            let repeated = Dictionary(grouping: names, by: \.self).filter { $0.value.count > 1 }.keys.sorted()
            #expect(repeated.isEmpty, "\(language): \(repeated)")
        }
    }

    @Test("A function shows one time and asks which Mac [control:function-search-macs]")
    func functionShowsOneTimeAndAsksWhichMac() throws {
        let wake = try #require(search("wake", facts: FunctionFacts()).functions.now.first)
        #expect(wake.hits.map(\.mac?.hostName) == ["Studio Mac", "MacBook Pro"])
        #expect(wake.hits.map(\.block) == [nil, .noWakeAddress])
        #expect(wake.block == nil)
        let lock = try #require(search("lock mac", facts: FunctionFacts()).functions.now.first)
        #expect(lock.hits.compactMap(\.mac) == [Self.studio, Self.laptop])

        let cloudflare = search("cloudflare", facts: FunctionFacts()).functions.all
        #expect(cloudflare.map { $0.hits.map(\.mac?.hostName) } == [["Studio Mac"]])
        let book = search("macbook", facts: FunctionFacts())
        #expect(book.macs == [Self.laptop])
        #expect(book.functions.all.isEmpty)
        #expect(search("zzz", facts: FunctionFacts()).isEmpty)

        let fourMacs = ["a", "b", "c", "d"].map { Self.mac("Mac \($0)", key: $0, endpoints: []) }
        func inCommands(_ query: String) -> [FunctionResult] {
            FunctionResults(query: query, macs: fourMacs, facts: FunctionFacts(isConnected: true)).inCommands
        }
        #expect(inCommands("connection check").first?.hits.compactMap(\.mac) == fourMacs)
        #expect(inCommands("connect").first?.function == .connect)
        #expect(inCommands("mac").count == 3)
        #expect(inCommands("commands").allSatisfy { $0.function != .commands })
    }

    @Test("In View-Only, the list says why, and no tool sends a message [control:function-stays]")
    func noToolSendsAMessageInViewOnly() async throws {
        let phone = try await makeDisplayFocusClientFixture(inputEnabled: false)
        let store = phone.store
        #expect(FunctionBlock.notes(on: store.notedInThisMac, facts: store.functionFacts) == [
            "View-Only is on. Turn it off in Vetro on the Mac."
        ])

        let sentBefore = await phone.transport.sentControlMessages.count
        for action in store.macToolActions where action.function.block(store.functionFacts) != nil {
            await action.run()
        }
        #expect(await phone.transport.sentControlMessages.count == sentBefore)
        await store.disconnect(reason: "test complete")
    }

    @Test("A result opens the page of its function and marks it one time [control:function-page-opens]")
    func resultOpensThePageOfItsFunction() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store, observesHardwareInput: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the first layout") { store.deviceDisplay.fit != nil }
            store.shownFunction = .recordTiming
            store.openPage = .settings
            try await waitForClientCondition(label: "the page opens") { root.presentedViewController != nil }
            let opened = ContinuousClock.now
            try await waitForClientCondition(label: "the mark goes away") { store.shownFunction == nil }
            #expect(ContinuousClock.now - opened < .seconds(3))

            let page = try #require(root.presentedViewController?.view)
            let text = try recognizedText(in: page)
            #expect(text.contains("Record Timing"), "\(text)")
            #expect(text.contains("Export Timing"), "\(text)")

            store.openPage = nil
            try await waitForClientCondition(label: "the page closes") { root.presentedViewController == nil }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("A mark with no control on the screen goes away [control:function-mark-ends]")
    func aMarkWithNoControlGoesAway() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: WorkspaceRootView(store: phone.store, observesHardwareInput: false)
            )
            window.makeKeyAndVisible()
            phone.store.shownFunction = .unlockMac
            try await waitForClientCondition(timeout: .seconds(8), label: "no mark") {
                phone.store.shownFunction == nil
            }
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "Search marks the control in both compact and wide panels [control:function-mark-controls]",
        arguments: [false, true]
    )
    func searchMarksAControlInThePanel(compact: Bool) async throws {
        let phone = try await makeDisplayFocusClientFixture()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: ToolFanView(
                setup: phone.store.screenSetup,
                isOverPicture: true,
                facts: FunctionFacts(isConnected: true),
                blocked: nil,
                macLine: "Studio Mac",
                listFrame: CGRect(x: -150, y: -300, width: compact ? 240 : 300, height: 600),
                isOpen: .constant(true),
                onSelect: { _ in },
                onEnd: {}
            ).environment(phone.store))
            window.makeKeyAndVisible()
            phone.store.shownFunction = .splitView
            try await waitForClientCondition(timeout: .seconds(6), label: "the end of the mark") {
                phone.store.shownFunction == nil
            }
        }
        await phone.store.disconnect(reason: "test complete")
    }

    private func search(_ query: String, facts: FunctionFacts) -> FirstScreenSearch {
        FirstScreenSearch(query: query, macs: [Self.studio, Self.laptop], facts: facts)
    }

    private static let appearance = "settings(VetroClient.SettingsDestination.appearance)"

    private static func folder(_ path: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: path)
    }

    private static func mac(
        _ name: String,
        key: String,
        endpoints: [String],
        wake: [String] = []
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: key, count: 64),
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil,
            wakeMACAddresses: wake
        )
    }
}
