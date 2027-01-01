import Foundation
import Testing
@testable import VetroHost

extension DesktopAskTests {
    enum FilingFollowUp: CaseIterable { case next, undo, edit, change, stop, locked }

    @Test("Only a verified file result can continue to another review", arguments: FilingFollowUp.allCases)
    func afterFiling(_ followUp: FilingFollowUp) async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = true
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Move Q3 receipts into a folder called Finance then click Preview"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        await desktop.next(on: mac)
        try #require(job.selection == plan && desktop.number == 1)
        if followUp == .edit {
            desktop.reviseFiles(on: mac)
            #expect(try desktop.preview.get().steps.map(\.value) == [
                "Move Q3 receipts into a folder called Finance", "click Preview"
            ])
            return
        }
        await job.approve(on: mac)
        guard case .moved(_, nil) = job.stage else {
            Issue.record("No filing result")
            return
        }
        let file = plan.destination.appending(path: "Q3 Receipt 1.pdf")
        switch followUp {
        case .next: break
        case .undo: await job.undo(on: mac)
        case .change: try Data("Edited".utf8).write(to: file)
        case .stop: desktop.cancel()
        case .locked: power.setScreenLocked(true)
        case .edit: return
        }
        await desktop.next(on: mac)
        #expect(windows.pressed.isEmpty)
        if followUp == .next {
            guard case let .review(control, .press, _) = desktop.phase else {
                Issue.record("No second review")
                return
            }
            #expect(desktop.number == 2 && control.name == "Preview" && desktop.filing == nil)
            await job.undo(on: mac)
            #expect(FileManager.default.fileExists(atPath: file.path))
        } else {
            #expect(desktop.phase != .looking && desktop.number == 1 && desktop.remaining.isEmpty)
            #expect(FileManager.default.fileExists(atPath: file.path) == (followUp != .undo))
        }
    }
}

extension DesktopAskTests {
    @Test("A named location stays separate from the filename search and a quoted title stays literal")
    func sourceFolder() throws {
        let request = try #require(FilingRequest("Move the Q3 receipts from Downloads into a folder called Finance"))
        #expect(request.query == "Q3 receipts")
        #expect(request.location == .downloads)
        #expect(request.folder == "Finance")
        #expect(request.matches("Q3 receipt 1.pdf"))
        #expect(FilingRequest("Create a folder named Trips on my Desktop")?.folder == "Trips")
        #expect(FilingRequest("Rename folder Notes to Papers in Documents")?.folder == "Papers")
        #expect(FilingRequest("Rename folder Notes to Papers in Documents")?.location == .documents)
        #expect(FilingRequest("Create folder “Books in Documents”")?.folder == "Books in Documents")
        #expect(FilingRequest("Put “Post on Desktop” into a new folder named “Plans”")?.query == "Post on Desktop")
        #expect(FilingRequest("Move PDFs from Downloads into a folder named Travel on my Desktop") == nil)
    }

    @Test("A named folder is offered before any scan or file change")
    func suggestLocation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Move receipts from Downloads into a folder called Finance"
        await desktop.find(on: mac)
        try #require(desktop.filing?.stage == .source)
        try requestImage(mac, name: "locations", height: 326, expected: [
            "Search Downloads", "Choose Folder", "Stop"
        ])
        #expect(desktop.filing?.stage == .source)
    }

    @Test("File requests keep a single folder name and match whole words")
    func folderNames() throws {
        let request = try #require(FilingRequest("Put the Q3 receipts in a folder named Finance"))
        #expect(request.folder == "Finance")
        #expect(request.query == "Q3 receipts")
        #expect(request.matches("q3_receipt-04.pdf"))
        #expect(!request.matches("Q31 Receipts.pdf"))
        #expect(request.matches("Q3 receipts-old.txt.bak"))
        #expect(!request.matches("Q2 receipts.pdf"))
        #expect(FilingRequest("Make a new folder called “Summer 2026”.")?.folder == "Summer 2026")
        for bad in ["", "../Other", "A/B", ".hidden", "Files.app", "A:B", "X then Send", "A;B"] {
            #expect(FilingRequest("Create folder named \(bad)") == nil, "\(bad)")
        }
    }

    @Test("The preview of files gets its rest, so an early click moves nothing [control:desktop-files-rest]")
    func filesRest() async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Put the Q3 receipts in a folder named Finance"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        desktop.talk.changedAt = .now - DesktopTalk.rest
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        await desktop.approveByHand(DesktopHand(.hardware), on: mac, job.approve)
        #expect(job.selection == plan && !FileManager.default.fileExists(atPath: plan.destination.path))
        try await waitUntil { desktop.talk.isRested() }
        await desktop.approveByHand(DesktopHand(.hardware), on: mac, job.approve)
        #expect(FileManager.default.fileExists(atPath: plan.destination.path))
    }

    @Test("Only confirmed matches move, and Undo restores their names without touching other files")
    func organizeAndUndo() async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Put the Q3 receipts in a folder named Finance"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        #expect(job.stage == .source)
        await job.approve(on: mac)
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        #expect(plan.items.map(\.name) == ["Q3 Receipt 1.pdf", "Q3 Receipt 2.pdf"])
        #expect(!FileManager.default.fileExists(atPath: plan.destination.path))
        let skipped = try #require(plan.items.last)
        job.include(skipped, false)
        await job.approve(on: mac)
        guard case let .moved(receipt, nil) = job.stage else { Issue.record("Move failed: \(job.stage)")
            return
        }
        #expect(receipt.count == 1)
        let file = "Q3 Receipt 1.pdf"
        #expect(try Data(contentsOf: plan.destination.appending(path: file)) == Data(file.utf8))
        #expect(try Data(contentsOf: root.appending(path: skipped.name)) == Data(skipped.name.utf8))
        await job.undo(on: mac)
        #expect(job.stage == .restored)
        #expect(try Data(contentsOf: root.appending(path: file)) == Data(file.utf8))
        #expect(!FileManager.default.fileExists(atPath: plan.destination.path))
    }

    @Test("Changing the app, cancelling, or switching to Show Me invalidates pending file approval", arguments: 0 ..< 3)
    func cancelFiling(reason: Int) async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Create a folder named Archive"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        switch reason {
        case 0: desktop.cancel()
        case 1: mac.showAskTargetsOnly(true)
        default: front.front = nil
        }
        await job.approve(on: mac)
        #expect(!FileManager.default.fileExists(atPath: plan.destination.path))
        #expect(desktop.filing == nil)
    }

    @Test("Undo refuses a conflicting name, an edited item or an extra item", arguments: 0 ..< 3)
    func changedReceipt(change: Int) async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = try #require(FilingRequest("Move Q3 receipts into a new folder called Records"))
        let plan = try await FilingPlan.inspect(request, in: root)
        var receipt = FilingReceipt(plan: plan)
        for _ in 0 ... plan.items.count {
            try receipt.advance(undo: false)
        }
        let file = try #require(plan.items.first).name
        let other = switch change {
        case 0: root.appending(path: file)
        case 1: plan.destination.appending(path: file)
        default: plan.destination.appending(path: "New file.txt")
        }
        try Data("New".utf8).write(to: other)
        #expect(throws: FilingProblem.changed) { try receipt.verifyUndo() }
        #expect(try Data(contentsOf: other) == Data("New".utf8))
    }

    @Test("A changed file or existing destination blocks the request before any move")
    func staleFiling() async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = try #require(FilingRequest("Move Q3 receipts into a new folder called Records"))
        let plan = try await FilingPlan.inspect(request, in: root)
        var receipt = FilingReceipt(plan: plan)
        try Data("other".utf8).write(to: root.appending(path: "Q3 Receipt 1.pdf"))
        #expect(throws: FilingProblem.changed) { try receipt.advance(undo: false) }
        #expect(!FileManager.default.fileExists(atPath: plan.destination.path))
        try FileManager.default.createDirectory(at: plan.destination, withIntermediateDirectories: false)
        await #expect(throws: FilingProblem.exists) { try await FilingPlan.inspect(request, in: root) }
    }

    func filingSample() throws -> URL {
        let files = FileManager.default
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        for file in ["Q3 Receipt 1.pdf", "Q3 Receipt 2.pdf", "Q2 Receipt.pdf", ".Q3 Receipt.pdf"] {
            try Data(file.utf8).write(to: root.appending(path: file))
        }
        try files.createDirectory(at: root.appending(path: "Q3 Receipt 3"), withIntermediateDirectories: false)
        try files.createSymbolicLink(
            at: root.appending(path: "Q3 Receipt link"), withDestinationURL: root.appending(path: "Q2 Receipt.pdf")
        )
        return root
    }
}

extension DesktopAskTests {
    @Test("A last-minute change of foreground app prevents folder creation inside the input gate")
    func filingLostFocus() async throws {
        let root = try filingSample()
        defer { try? FileManager.default.removeItem(at: root) }
        let applications = DesktopApplications(
            running: { [] },
            activate: { _, _ in false },
            isFrontmost: { _ in false }
        )
        let mac = try makeMac(applications: applications)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Create a folder called Receipts"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        await job.approve(on: mac)
        #expect(job.stage == .failed(.interrupted))
        #expect(!FileManager.default.fileExists(atPath: plan.destination.path))
    }
}

extension DesktopAskTests {
    @Test("Rename shows both folder names and Undo preserves the enclosed files")
    func renameFolder() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let files = FileManager.default
        let root = try filingSample()
        defer { try? files.removeItem(at: root) }
        let source = root.appending(path: "Q3 Receipt 3")
        let child = source.appending(path: "Ticket.txt")
        let original = Data("Ticket".utf8)
        try original.write(to: child)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Rename the folder “Q3 Receipt 3” to “Rail tickets”"
        await ask.find(on: mac)
        let job = try #require(ask.filing)
        await job.inspect(root, on: mac)
        let plan = try #require(job.selection)
        #expect(plan.destination.lastPathComponent == "Rail tickets")
        #expect(try Data(contentsOf: child) == original)
        #expect(!files.fileExists(atPath: plan.destination.path))
        await job.approve(on: mac)
        guard case .moved(_, nil) = job.stage else { Issue.record("No rename result \(job.stage)")
            return
        }
        #expect(try Data(contentsOf: plan.destination.appending(path: "Ticket.txt")) == original)
        #expect(!files.fileExists(atPath: source.path))
        await job.undo(on: mac)
        #expect(job.stage == .restored)
        #expect(try Data(contentsOf: child) == original)
        #expect(!files.fileExists(atPath: plan.destination.path))
    }

    @Test("A folder rename rejects a symlink, a replacement and a conflicting Undo")
    func renameConflict() async throws {
        for name in ["../out", ".hidden", "Paper.app", "link/child", "a:b"] {
            #expect(FilingRequest("Rename folder \(name) to Archive") == nil)
            #expect(FilingRequest("Rename folder Notes to \(name)") == nil)
        }
        let files = FileManager.default
        let root = try filingSample()
        defer { try? files.removeItem(at: root) }
        let source = root.appending(path: "Q3 Receipt 3")
        let link = root.appending(path: "Reference")
        try files.createSymbolicLink(at: link, withDestinationURL: source)
        let viaLink = try #require(FilingRequest("Rename folder Reference to Archive"))
        await #expect(throws: FilingProblem.self) { try await FilingPlan.inspect(viaLink, in: root) }
        let intent = try #require(FilingRequest("Rename folder Q3 Receipt 3 to Archive"))
        let first = try await FilingPlan.inspect(intent, in: root)
        var old = FilingReceipt(plan: first)
        try files.moveItem(at: source, to: root.appending(path: "Elsewhere"))
        try files.createDirectory(at: source, withIntermediateDirectories: false)
        #expect(throws: FilingProblem.changed) { try old.advance(undo: false) }
        #expect(!files.fileExists(atPath: first.destination.path))
        var receipt = try await FilingReceipt(plan: FilingPlan.inspect(intent, in: root))
        try receipt.advance(undo: false)
        try files.createDirectory(at: source, withIntermediateDirectories: false)
        #expect(throws: FilingProblem.changed) { try receipt.verifyUndo() }
        #expect(throws: FilingProblem.changed) { try receipt.advance(undo: true) }
        #expect(files.fileExists(atPath: source.path) && files.fileExists(atPath: first.destination.path))
    }
}
