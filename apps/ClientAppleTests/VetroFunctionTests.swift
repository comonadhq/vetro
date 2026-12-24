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
        #expect(secondHome.problems == ["wakeMac has 2 homes: [\"LobbyExtra.swift\", \"MacDetailsSheetView.swift\"]"])
        let secondStart = audit.adding("Task { await store.wakeHost(host) }", to: "WorkspaceLobbyView.swift")
        #expect(secondStart.problems == [
            "wakeHost( starts in [\"MacDetailsSheetView.swift\", \"WorkspaceLobbyView.swift\"]"
        ])
        let noHome = audit.adding("static let teleport = VetroFunction(", to: "VetroFunction.swift")
        #expect(noHome.problems == ["teleport has 0 homes: []", "teleport has no start call"])
        let noTiles = audit.replacing("store.macToolActions", with: "[]", in: "MacPanelView.swift")
        #expect(noTiles.problems == ["store.macToolActions starts in []"])
        let otherPage = audit
            .replacing(".home(.appearance)", with: "", in: "GeneralSettingsView.swift")
            .adding("list.home(.appearance)", to: "SecuritySettingsView.swift")
        #expect(otherPage.problems == ["appearance is in SecuritySettingsView.swift, not in settings(\(Self.general))"])
    }

    @Test(
        "A search by the name of a function gives the function first [control:function-search-home]",
        arguments: [FunctionFacts(), FunctionFacts(isConnected: true)]
    )
    func searchFindsEachFunction(facts: FunctionFacts) {
        let macs = [Self.studio, Self.laptop]
        func found(_ query: String) -> [String] {
            VetroFunction.hits(for: query, macs: macs, facts: facts).map(\.function.id)
        }
        for function in VetroFunction.all {
            #expect(found(String(localized: function.title)).first == function.id)
        }
        #expect(found("face") == ["appLock"])
        #expect(Set(found("  LOCK mac ")) == ["lockMac", "unlockMac"])
        #expect(found("privacy policy") == ["legalTexts"])
        #expect(found("terms of use") == ["legalTexts"])
        #expect(found("audio") == ["macAudio"])
        #expect(found("zzz").isEmpty)
        #expect(found("   ").isEmpty)
    }

    @Test("The functions that work come before the others, but a full name comes first [control:function-search-order]")
    func searchPutsWorkingFunctionsFirst() {
        func found(_ query: String) -> [String] {
            VetroFunction.hits(for: query, macs: [], facts: FunctionFacts()).map(\.function.id)
        }
        #expect(found("touch") == ["touch", "appLock"])
        #expect(found("touc") == ["appLock", "touch"])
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

    @Test("A function of one Mac has one result for each Mac [control:function-search-macs]")
    func functionsOfOneMacNameTheirMac() {
        let wake = search("wake", facts: FunctionFacts())
        #expect(wake.functions.map(\.function.id) == ["wakeMac", "wakeMac"])
        #expect(wake.functions.map(\.mac?.hostName) == ["Studio Mac", "MacBook Pro"])
        #expect(wake.functions.map(\.block) == [nil, .noWakeAddress])

        #expect(search("cloudflare", facts: FunctionFacts()).functions.map(\.mac?.hostName) == ["Studio Mac"])
        let book = search("macbook", facts: FunctionFacts())
        #expect(book.macs == [Self.laptop])
        #expect(book.functions.isEmpty)
        #expect(search("zzz", facts: FunctionFacts()).isEmpty)

        let fourMacs = ["a", "b", "c", "d"].map { Self.mac("Mac \($0)", key: $0, endpoints: []) }
        func inCommands(_ query: String) -> [FunctionHit] {
            VetroFunction.hitsInCommands(for: query, macs: fourMacs, facts: FunctionFacts(isConnected: true))
        }
        #expect(inCommands("connection check").map(\.mac) == fourMacs)
        #expect(inCommands("connect").prefix(4).map(\.function.id) == Array(repeating: "connect", count: 4))
        #expect(Set(inCommands("mac").map(\.function.id)).count == 3)
        #expect(inCommands("commands").allSatisfy { $0.function != .commands })
    }

    @Test("In View-Only, the list says why, and no tool sends a message [control:function-stays]")
    func noToolSendsAMessageInViewOnly() async throws {
        let phone = try await makeDisplayFocusClientFixture(inputEnabled: false)
        let store = phone.store
        #expect(FunctionBlock.notes(on: VetroFunction.thisMac, facts: store.functionFacts) == [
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
            #expect(text.contains("Export Walk Trace"), "\(text)")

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

    private func search(_ query: String, facts: FunctionFacts) -> FirstScreenSearch {
        FirstScreenSearch(query: query, macs: [Self.studio, Self.laptop], facts: facts)
    }

    private static let general = "VetroClient.SettingsDestination.general"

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
