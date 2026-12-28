import CoreGraphics
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("A table answer needs reading consent and uses the value from the requested row only")
    func tableValue() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            title: "Project assignments",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Task").placed(x: 20, y: 60),
                .text("Owner").placed(x: 210, y: 61),
                .text("Due date").placed(x: 380, y: 60),
                .text("Studio").placed(x: 20, y: 124),
                .text("Alex").placed(x: 210, y: 125),
                .text("3 Jan 2027").placed(x: 380, y: 124),
                .text("Book studio").placed(x: 20, y: 186),
                .text("Mina").placed(x: 210, y: 187),
                .text("30 Dec 2026").placed(x: 380, y: 186)
            ]
        )])
        desktop.words = "Who owns Book studio?"
        await desktop.find(on: mac)
        try #require(desktop.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(reading) = desktop.phase else {
            Issue.record("Missing project list")
            return
        }
        let answer = reading.answer(desktop.words)
        #expect(answer.title == "Owner · Mina")
        #expect(answer.value?.cell.frame == CGRect(x: 210, y: 187, width: 80, height: 20))
        #expect(answer.rows.map(\.id) == [2])
        #expect(answer.spoken.contains("Book studio") && answer.spoken.contains("Mina"))
        #expect(!answer.spoken.contains("Dec") && !answer.spoken.contains("Alex"))
        #expect(reading.answer("When is Book studio due?").title == "Due date · 30 Dec 2026")
        #expect(reading.answer("What's the owner of Studio?").title == "Owner · Alex")
        #expect(reading.answer("Read the Due date for “Studio”").title == "Due date · 3 Jan 2027")
        #expect(!DesktopReading.permitsSuggestion("Who owns Book studio?"))
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
        try requestImage(mac, name: "table", height: 380, expected: ["Owner", "Mina", "Book studio", "Read Aloud"])
    }

    @Test("Value lookup refuses partial tables, conflicting labels, uneven rows and shifted columns")
    func ambiguousTables() {
        func answer(_ grid: [[String]], offset: Int = 0, partial: Bool = false) -> DesktopReading.Answer {
            var fragments: [DesktopReading.Fragment] = []
            for (row, cells) in grid.enumerated() {
                for (column, text) in cells.enumerated() {
                    let start = column * 120 + (row > 0 && column == 1 ? offset : 0)
                    let frame = CGRect(x: start, y: row * 40, width: 70, height: 24)
                    fragments.append(.init(text: text, frame: frame))
                }
            }
            let reading = DesktopReading(fragments, image: true, partial: partial)
            return reading.answer("What is the status for Rail?")
        }
        let grid = [["Expense", "Status"], ["Rail", "Paid"]]
        #expect(answer(grid).title == "Status · Paid")
        for result in [
            answer(grid, partial: true), answer(grid, offset: 100), answer(grid, offset: -80),
            answer(grid + [["Rail", "Unpaid"]]), answer(grid + [["Tram"]]),
            answer([["Item", "Status", "Status"], ["Rail", "Paid", "Refunded"]]),
            answer([["Item", "Status"], ["Light rail", "Paid"]]),
            answer([["Status", "Item"], ["Paid", "Rail"]]),
            answer([["Rail Paid"]])
        ] {
            #expect(result.title.hasPrefix("Check the table"))
            #expect(!result.speakRow)
        }
    }
}
