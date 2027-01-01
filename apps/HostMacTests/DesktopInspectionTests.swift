import AppKit
import AskEngine
import CoreProtocol
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("Corrections, natural conjunctions and Find keep the literal text in one step")
    func compoundSteps() throws {
        let input = "Open Mail, actually open Notes and find “summer then winter” in the document"
            + " and show me the next match"
        let plan = try DesktopPlan.make(input)
        #expect(plan.steps.map(\.value) == ["open Notes", "Find", "Type “summer then winter” into Find", "Find Next"])
        let fill = try DesktopPlan.make("Fill Subject with \"A, actually B and open Mail; then C\"")
        #expect(fill.steps.map(\.value) == ["Type \"A, actually B and open Mail; then C\" into Subject"])
        let spoken = try DesktopPlan.make("Open Calculator and add 2 and 2.")
        #expect(spoken.steps.map(\.value) == [
            "Open Calculator", "Press All Clear in Calculator",
            "Press 2 in Calculator", "Press + in Calculator",
            "Press 2 in Calculator", "Press = in Calculator"
        ])
        #expect(try DesktopPlan.make("Find “A.” in the document.").steps.last?.value == "Type “A.” into Find")
        #expect(try DesktopPlan.make("Open https://example.com/a.").steps.first?.value == "Open https://example.com/a.")
        let long = Array(repeating: "Find “x”", count: 10).joined(separator: "; ")
        #expect(try DesktopPlan.make(long).steps.count == 20)
        #expect(throws: AskPlan.Problem.self) { try DesktopPlan.make(long + "; Next") }
    }

    @Test("Read asks first, uses only static text and reports which visible rows it counted")
    func visibleReading() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        windows.show([FakePart(
            role: "AXWindow",
            title: "Receipts",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Rail ticket").placed(x: 10, y: 100), .text("£24.60").placed(x: 240, y: 101),
                .text("Rail pass").placed(x: 10, y: 140), .text("£12.45").placed(x: 240, y: 139),
                .text("Hotel").placed(x: 10, y: 180), .text("£92.00").placed(x: 240, y: 180),
                FakePart(role: "AXTextField", title: "Title", text: "Rail £50").placed(x: 10, y: 220)
            ]
        )])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Total rail"
        await desktop.find(on: mac)
        #expect(desktop.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts }.isEmpty)
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(reading) = desktop.phase else {
            Issue.record("Missing reading \(desktop.phase)")
            return
        }
        #expect(reading.rows.count == 3)
        #expect(reading.answer("Total rail").title == "£37.05 across 2 visible rows")
        #expect(reading.answer("total").rows.count == 3)
        #expect(reading.answer("total").title.hasPrefix("£129.05"))
        #expect(windows.state.withLock { $0.rolesOfReadTexts }.allSatisfy { $0 == "AXStaticText" })
        #expect(desktop.request?.inspection?.imageArea == nil)
        try requestImage(mac, name: "reading", height: 388, expected: ["Rail ticket", "Rail pass", "Read Aloud"])
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        windows.open(.window("Another document"))
        try await Task.sleep(for: .milliseconds(550))
        #expect(desktop.phase == .ended(.changed))
        #expect(desktop.words.isEmpty)
    }

    @Test("Missing values, mixed currencies and partial windows never produce a guessed sum")
    func mixedAmounts() {
        let labels = ["£5.30", "$22.00", "2 x £4.00", "Price pending"]
        for list in [Array(labels.prefix(2)), [labels[2]], [labels[3]], [labels[0]]] {
            let fragments = list.enumerated().map { offset, text in
                DesktopReading.Fragment(text: text, frame: CGRect(x: 1, y: 45 * offset, width: 90, height: 20))
            }
            let reading = DesktopReading(fragments, image: false, partial: list == [labels[0]])
            #expect(reading.answer("total visible amounts").title.contains("Check the rows"))
        }
    }

    @Test("The reader stops at protected fields and ignores dialog text")
    func protectedDocument() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        for part in [FakePart(role: "AXTextField", subrole: "AXSecureTextField"), .sheet([.text("Private")])] {
            windows.show([.window("Document", [part, .text("Draft").placed(x: 10, y: 10)])])
            let desktop = mac.ask.services.desktop
            desktop.words = "Read this window"
            await desktop.find(on: mac)
            await desktop.inspect(on: mac, image: false)
            #expect(desktop.phase == .ended(.changed))
            #expect(desktop.words.isEmpty)
            desktop.reset()
        }
    }

    @Test("A scroll needs one approval, one unchanged window and a measured position")
    func reviewedScroll() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        windows.show([FakePart(
            role: "AXWindow",
            title: "List",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [bar]
        )])
        desktop.words = "Scroll down"
        await desktop.find(on: mac)
        #expect(desktop.phase == .scroll(0.5, 0.65))
        #expect(windows.state.withLock { $0.scrolls }.isEmpty)
        await desktop.approveScroll(on: mac)
        await desktop.approveScroll(on: mac)
        #expect(windows.state.withLock { $0.scrolls } == [0.65])
        #expect(desktop.phase == .ended(.done))
        desktop.reset()
        desktop.words = "Scroll up"
        await desktop.find(on: mac)
        windows.edit("AXScrollBar") { $0.number = 0.25 }
        await desktop.approveScroll(on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(windows.state.withLock { $0.scrolls } == [0.65])
    }

    @Test("Website previews reject ambiguous hosts, private schemes and credentials")
    func webAddress() {
        #expect(DesktopSite.destination("Open example.org/page")?.absoluteString == "https://example.org/page")
        #expect(DesktopSite.destination("Search the web for two words")?.query == "q=two%20words")
        for bad in [
            "file:///notes",
            "https://me@site.com",
            "http://example.org",
            "127.0.0.1",
            "local",
            "mailto:mail@example.com",
            "example.org:8080",
            "example.org\\@example.com"
        ] {
            #expect(DesktopSite.destination("Visit " + bad) == nil)
        }
    }
}

extension DesktopAskTests {
    @Test("A form keeps a semicolon in the intended field, then previews the other field")
    func formFilling() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = true
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Draft", [
            FakePart(role: "AXTextField", title: "Recipient").placed(x: 10, y: 40),
            FakePart(role: "AXTextField", title: "Subject").placed(x: 10, y: 80),
            .button("Send").placed(x: 10, y: 120)
        ])])
        desktop.words = "Please fill the Recipient field with “Alex” and set Subject to “First; then second”"
        await desktop.find(on: mac)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Recipient: Alex"])
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Recipient: Alex", "Subject: First; then second"])
        #expect(windows.pressed.isEmpty)
    }

    private func showCalculator() throws {
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.calculator"), name: "Calculator"),
            opensWebPages: false
        )
    }

    @Test("Arithmetic sequences are scoped to Calculator and never reuse a press")
    func numbers() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        #expect(try DesktopPlan.make("Press 2 in Calculator").steps.map(\.value) == ["Press 2 in Calculator"])
        windows.show([.window("Calculation", [
            .text("9").placed(x: 20, y: 70), .button("All Clear").placed(x: 110, y: 70),
            .button("2").placed(x: 20, y: 10), .button("Plus").placed(x: 110, y: 10),
            .button("Equals").placed(x: 200, y: 10)
        ])])
        desk.words = "add 2 and 2"
        await desk.find(on: mac)
        await desk.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        desk.reset()
        try showCalculator()
        desk.words = "add 2 and 2"
        await desk.find(on: mac)
        for count in 0 ..< 5 {
            #expect(windows.pressed.count == count)
            await desk.approve(on: mac)
            await desk.approve(on: mac)
            await desk.next(on: mac)
        }
        #expect(windows.pressed == ["All Clear", "2", "Plus", "2", "Equals"])
        #expect(desk.feedback == .unchanged)
    }

    @Test("An unfinished calculation needs a unique reviewed All Clear before any digit")
    func pendingCalculation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        try showCalculator()
        for titles in [["C", "Clear"], ["Clear History", "Clear Memory"], ["AC", "All Clear"]] {
            let keys = titles.enumerated().map { index, name in
                FakePart.button(name).placed(x: 20 + CGFloat(index) * 90, y: 60)
            }
            windows.show([.window("Calculation", keys + [.button("2").placed(x: 20, y: 10)])])
            desk.words = "calculate 2+2"
            await desk.find(on: mac)
            #expect(desk.remaining.isEmpty)
            await desk.approve(on: mac)
            await desk.next(on: mac)
            #expect(windows.pressed.isEmpty)
            desk.reset()
        }
        windows.show([.window("Calculation", [.button("AC").placed(x: 20, y: 60)])])
        desk.words = "calculate 2+2"
        await desk.find(on: mac)
        #expect(windows.pressed.isEmpty)
        await desk.approve(on: mac)
        #expect(windows.pressed == ["AC"])
    }

    @Test("A search result is picked from real page links and its address must remain unchanged")
    func searchResults() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let plan = try DesktopPlan.make("Search for “C++ & Swift” on GitHub then review the results")
        #expect(plan.steps.first?.value == "Visit https://github.com/search?q=C%2B%2B%20%26%20Swift")
        let browser = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Safari"), name: "Safari"),
            opensWebPages: true
        )
        front.front = browser
        windows.show([.window("Results", [FakePart(role: "AXWebArea", parts: [
            FakePart(role: "AXLink", title: "Second result").placed(x: 10, y: 180),
            FakePart(role: "AXLink", title: "First result").placed(x: 10, y: 70)
        ])])])
        windows.state.withLock { $0.link = URL(string: "https://example.org/1") }
        desktop.words = "Review the results"
        await desktop.find(on: mac)
        guard case let .choose(links, _) = desktop.phase else {
            Issue.record("Expected links, got \(desktop.phase)")
            return
        }
        let link = try #require(links.first)
        #expect(link.name == "First result")
        desktop.choose(link, on: mac)
        #expect(desktop.canInspectLink(link, on: mac))
        let look = try #require(desktop.request?.look)
        let selected = await mac.accessibilityReader.link(link, in: look, while: { true })
        let destination = try #require(selected)
        let original = destination.isCurrent(while: { true })
        #expect(original)
        windows.state.withLock { $0.link = URL(string: "https://example.org/2") }
        let changed = destination.isCurrent(while: { true })
        #expect(!changed)
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test(
        "The named row disambiguates two buttons and the label is checked just before the press",
        arguments: [true, false]
    )
    func namedRow(replaced: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            title: "Trips",
            frame: CGRect(x: 0, y: 0, width: 640, height: 420),
            parts: [
                .text("Rail").placed(x: 20, y: 60), .button("Preview").placed(x: 125, y: 60),
                .text("Bus").placed(x: 20, y: 130), .button("Preview").placed(x: 125, y: 130)
            ]
        )])
        desktop.words = "Click Preview next to “Rail”"
        await desktop.find(on: mac)
        #expect(desktop.phase == .rowConsent("Click Preview", "Rail"))
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await desktop.resolveRow(on: mac)
        guard case let .review(control, .press, .exactName) = desktop.phase else {
            Issue.record("Expected a review of the selected row, got \(desktop.phase)")
            return
        }
        #expect(desktop.frame(of: control)?.minY == 60)
        if replaced {
            windows.state.withLock { state in
                for key in state.parts.keys where state.parts[key]?.text == "Rail" { state.parts[key]?.text = "Air" }
            }
        }
        await desktop.approve(on: mac)
        #expect(windows.pressed == (replaced ? [] : ["Preview"]))
    }
}

extension DesktopAskTests {
    @Test("Browser verification waits for the exact loaded page and stops on a change of app")
    func pageReadiness() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let browser = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Safari"), name: "Safari"),
            opensWebPages: true
        )
        front.front = browser
        let address = try #require(URL(string: "https://example.org/search?q=swift"))
        let page = FakePart(role: "AXWebArea")
        windows.show([.window("Results", [page])])
        let reader = mac.accessibilityReader
        windows.state.withLock { $0.link = address }
        #expect(await reader.pageState(for: address, in: browser, while: { true }) == .unknown)
        windows.state.withLock { $0.loaded = false }
        #expect(await reader.pageState(for: address, in: browser, while: { true }) == .pending)
        windows.state.withLock { $0.loaded = true }
        #expect(await reader.pageState(for: address, in: browser, while: { false }) == .unknown)
        let desktop = mac.ask.services.desktop
        let request = DesktopAsk.Request(browser, words: "Visit " + address.absoluteString)
        desktop.request = request
        defer { desktop.reset() }
        #expect(await desktop.verifyPage(address, in: browser, request: request, on: mac))
        windows.show([.window("Results", [page, page])])
        #expect(await reader.pageState(for: address, in: browser, while: { true }) == .unknown)
        windows.show([.window("Results", [page])])
        windows.state.withLock { $0.link = URL(string: "https://example.org/other") }
        #expect(await reader.pageState(for: address, in: browser, while: { true }) == .unknown)
        front.front = nil
        #expect(await !(desktop.verifyPage(address, in: browser, request: request, on: mac)))
    }
}

extension DesktopAskTests {
    @Test("An approved Load More only looks for the original target once the list changes", arguments: [true, false])
    func revealTarget(changed: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        let more = FakePart.button("Load More").placed(x: 100, y: 100)
        windows.show([.window("List", [more])])
        defer {
            windows.state.withLock { $0.afterPress = nil }
            ask.reset()
        }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        #expect(ask.revealTitle == "Load More" && ask.canLookFurther)
        if changed {
            try requestImage(
                mac,
                name: "recovery",
                height: 334,
                expected: ["Load More", "Read This Window", "Edit Request"]
            )
            windows.state.withLock { state in
                state.afterPress = { [windows] in
                    windows.changeFirst([.window("List", [.button("Preview").placed(x: 100, y: 80)])])
                }
            }
        }
        await ask.lookFurther(on: mac, expand: true)
        guard case let .review(button, .press, .exactName) = ask.phase else {
            Issue.record("Missing expansion review \(ask.phase)")
            return
        }
        #expect(button.name == "Load More" && windows.pressed.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Load More"])
        if changed {
            guard case let .review(target, .press, .exactName) = ask.phase else {
                Issue.record("Missing original review \(ask.phase)")
                return
            }
            #expect(target.name == "Preview")
            #expect(ask.remaining.first?.value == "Search")
        } else {
            #expect(ask.feedback == .unchanged && ask.canEdit)
            ask.edit(on: mac)
            #expect(try ask.preview.get().steps.map(\.value) == ["Preview", "Search"])
        }
    }

    @Test("A missing, duplicated or replaced Load More never starts another command")
    func revealChanged() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let more = FakePart.button("Load More").placed(x: 50, y: 40)
        let other = FakePart.button("Show More").placed(x: 100, y: 80)
        windows.show([.window("List", [more, other])])
        ask.words = "Preview"
        await ask.find(on: mac)
        #expect(ask.revealTitle == nil)
        ask.reset()
        windows.show([.window("List", [more])])
        ask.words = "Preview"
        await ask.find(on: mac)
        #expect(ask.revealTitle == "Load More")
        windows.show([.window("List", [other])])
        await ask.lookFurther(on: mac, expand: true)
        await ask.approve(on: mac)
        #expect(ask.canEdit && ask.words == "Preview")
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("Due dates use visible rows only, keep ties and wait for a reading decision")
    func dueDates() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            title: "Project deadlines",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Proofread copy").placed(x: 20, y: 60), .text("2 Jan 2027").placed(x: 230, y: 61),
                .text("Book studio").placed(x: 20, y: 124), .text("2026-12-30").placed(x: 230, y: 124),
                .text("Confirm audio").placed(x: 20, y: 186), .text("December 30, 2026").placed(x: 230, y: 186)
            ]
        )])
        desktop.words = "Which task is due first?"
        await desktop.find(on: mac)
        try #require(desktop.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(reading) = desktop.phase else {
            Issue.record("Missing list of deadlines")
            return
        }
        let answer = reading.answer(desktop.words)
        #expect(answer.rows.map(\.id) == [1, 2])
        #expect(answer.title.contains("Earliest") && answer.speakRow)
        #expect(answer.spoken.contains("Book studio") && !answer.spoken.contains("Proofread"))
        #expect(reading.answer("What's due last?").rows.map(\.id) == [0])
        #expect(reading.answer("Which is due first?").rows.map(\.id) == [1, 2])
        #expect(!DesktopReading.permitsSuggestion("What is the earliest deadline?"))
        #expect(windows.pressed.isEmpty)
        try requestImage(mac, name: "deadlines", height: 405, expected: ["Book studio", "Confirm audio", "Read Aloud"])
    }

    @Test("Time comparisons handle noon, midnight and leap years and refuse incomplete evidence")
    func scheduleOrder() {
        func read(_ entries: [String], partial: Bool = false) -> DesktopReading {
            let fragments = entries.enumerated().map { index, value in
                DesktopReading.Fragment(text: value, frame: CGRect(x: 0, y: index * 40, width: 250, height: 20))
            }
            return DesktopReading(fragments, image: false, partial: partial)
        }
        let sample = read(["Studio 12:30 pm", "Intro 12:45 AM", "Dinner 19:10", "Check-in 00:45"])
        #expect(sample.answer("Which starts first?").rows.map(\.id) == [1, 3])
        #expect(sample.answer("Latest time").rows.map(\.id) == [2])
        let dates = read(["Trial 29 Feb 2028 at 10:30", "Wrap 2028-02-29 9:15", "Demo Mar 1, 2028 09:00"])
        #expect(dates.answer("What’s due first?").rows.map(\.id) == [1])
        #expect(dates.answer("Latest date").rows.map(\.id) == [2])
        for bad in [
            "No due date", "Trial 12/01/2027", "Impossible 29 Feb 2027", "Unknown 2026-04-31",
            "Start 2026-10-01 End 2026-10-03", "No year 1 Mar", "Due 12:00", "Trial 2026-03-12 17:17",
            "Travel 2026-07-10 to tomorrow", "Postponed from 12 May 2026 to 3 June"
        ] {
            let response = read(["Task 2027-02-10", bad]).answer("Which is due first?")
            #expect(response.title.hasPrefix("Check the rows") && !response.speakRow, "\(bad)")
        }
        let worksheet = read(["Task    Due date", "Reply tomorrow", "Record today", "Ship tomorrow"])
        #expect(worksheet.answer("Which task is due first?").rows.map(\.id) == [2])
        #expect(worksheet.answer("Latest deadline").rows.map(\.id) == [1, 3])
        for bad in [
            "28:00", "13:30 pm", "05:69", "12:45 GMT", "10:20 - 11:00", "tomorrow 12:15",
            "Depart 07:15 JST", "Friday 09:00", "Sun 23:05", "18:35 local time"
        ] {
            #expect(read(["Start 09:15", bad]).answer("Latest time").title.hasPrefix("Check the rows"), "\(bad)")
        }
        #expect(read(["A 09:30"], partial: true).answer("Earliest time").title.hasPrefix("Check the rows"))
        #expect(sample.answer("Earliest date").title.hasPrefix("Check the rows"))
        #expect(!DesktopReading.permitsSuggestion("Which meeting starts first?"))
        #expect(!DesktopReading.recognizes("Click Next"))
    }
}
