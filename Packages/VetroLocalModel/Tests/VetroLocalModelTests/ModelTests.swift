import Foundation
import Testing
@testable import VetroLocalModel

struct ModelTests {
    @Test("Removing a paused model also removes the saved prefix, even across restarts")
    func clearPartial() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "weights.gguf")
        let saved = file.appendingPathExtension("partial")
        try Data("saved prefix".utf8).write(to: saved)
        let local = LocalControlModel(file: file)
        try await local.remove()
        #expect(!FileManager.default.fileExists(atPath: saved.path))
    }

    @Test("The model only follows secure redirects to its file hosts [control:ask-download-hosts]")
    func hosts() throws {
        for address in ["https://huggingface.co/model", "https://cas-bridge.xethub.hf.co/weights"] {
            #expect(try DownloadProgress.allows(#require(URL(string: address))))
        }
        for address in [
            "http://huggingface.co/model", "https://user@huggingface.co/model", "https://example.org/model",
            "https://otherhuggingface.co/model", "https://cdn.hf.co:5000/model", "https://hf.co.example.org/file"
        ] {
            #expect(try !DownloadProgress.allows(#require(URL(string: address))))
        }
    }

    @Test("Cancellation leaves an existing file untouched and removal is safe to repeat [control:ask-download-cancel]")
    func cancelledDownload() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("previous".utf8)
        try data.write(to: file)
        let local = LocalControlModel(file: file)
        let download = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await local.install { _ in }
        }
        await #expect(throws: CancellationError.self) { try await download.value }
        #expect(try Data(contentsOf: file) == data)
        try await local.remove()
        try await local.remove()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(
        "The full download verifies, loads and can be removed [control:ask-download-install]",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_DOWNLOAD"] == "1")
    )
    func downloadAndRemove() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "test.gguf")
        let local = LocalControlModel(file: file)
        try await local.install { _ in }
        #expect(ModelDownload(file: file).installed)
        let controls = ["Search (field)", "Today (button)", "Next Month (button)"]
        let answer = try await local.pick(from: controls, for: "Go back to today's date", in: "Calendar")
        #expect(answer == "Today (button)")
        try await local.remove()
        #expect(!ModelDownload(file: file).installed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test(
        "A downloaded model can only return a control from this screen [control:ask-local-pick]",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] != nil)
    )
    func localInference() async throws {
        guard let path = ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] else { return }
        let model = LocalControlModel(file: URL(filePath: path))
        let names = ["Delete (button)", "Search (field)", "Today (button)", "Next Month (button)"]
        let answer = try await model.pick(from: names, for: "Go back to today's date", in: "Calendar")
        #expect(answer == "Today (button)")
        #expect(try await model.pick(from: [], for: "Next Month", in: "Calendar") == nil)
        let plans = ["Scroll down", "Place the window on the left", "Center the window"]
        let plan = try await model.pick(from: plans, for: "Put this on the left half", in: "Notes", task: .plan)
        #expect(plan == "Place the window on the left")
        let rows = ["Departure 10:42", "Arrival 12:35", "Coach B"]
        let row = try await model.pick(from: rows, for: "When does the train arrive?", in: "Tickets", task: .evidence)
        #expect(row == "Arrival 12:35")
    }

    @Test("The model rejects a truncated or altered file [control:ask-download-digest]")
    func corruptModel() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("GGUF".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = LocalControlModel(file: url)
        await #expect(throws: ModelError.invalidFile) {
            try await model.pick(from: ["Search"], for: "Find", in: "Notes")
        }
        let stream = try FileHandle(forWritingTo: url)
        try stream.truncate(atOffset: UInt64(ModelDownload.bytes))
        try stream.close()
        #expect(ModelDownload(file: url).installed)
        await #expect(throws: ModelError.invalidFile) {
            try await model.pick(from: ["Search"], for: "Find", in: "Notes")
        }
    }
}

extension ModelTests {
    @Test("Shutdown rejects late model requests before opening a file")
    func closedModel() async {
        let model = LocalControlModel(file: URL.temporaryDirectory.appending(path: UUID().uuidString))
        await model.shutdown()
        await model.unload()
        await #expect(throws: CancellationError.self) {
            try await model.pick(from: ["Preview"], for: "Show my draft", in: "Editor")
        }
        await #expect(throws: CancellationError.self) {
            try await model.steps(for: "Read the window", options: ["Read this window"])
        }
        await #expect(throws: CancellationError.self) {
            try await model.explain(text: "Visible", question: "What is visible?") { _ in
                Issue.record("A closed model sent an answer")
                return false
            }
        }
    }

    @Test(
        "A downloaded model explains a ticket and chooses a plan in either order",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] != nil)
    )
    @MainActor
    func localAnswers() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"])
        let model = LocalControlModel(file: URL(filePath: path))
        let choices = [
            "Preview", "Read visible text in this window", "Scroll down", "Scroll up", "Place the window on the left",
            "Place the window on the right", "Center the window", "Make the window fill the screen",
            "Find the next occurrence"
        ]
        for options in [choices, choices.reversed()] {
            let plan = try await model.steps(for: "Center this window and read the visible text", options: options)
            #expect(plan == ["Center the window", "Read visible text in this window"])
        }
        var updates: [String] = []
        let ticket = "Train to Bristol\nPlatform 6\nDeparture 10:15"
        try await model.explain(text: ticket, question: "Which platform do I need?") { text in
            updates.append(text)
            return true
        }
        let answer = try #require(updates.last)
        #expect(updates.count > 1 && updates.allSatisfy(answer.hasPrefix))
        #expect(answer.contains("6") && !answer.contains("<think>"))
        await #expect(throws: CancellationError.self) {
            try await model.explain(text: ticket, question: "Which platform?") { _ in false }
        }
        #expect(try await model.pick(from: ["Today"], for: "Show today", in: "Calendar") == "Today")
    }

    @Test("A model plan must be one complete list of available titles")
    func planChoices() {
        let choices = ["Center the window", "Read visible text in this window"]
        #expect(PlanSelection.parse(#"["Center the window"]"#, options: choices) == ["Center the window"])
        for text in [
            "Click Send", #"["Send"]"#, #"["Center the window" "#, #"["Center the window"] and more"#,
            #"["Center the window","Center the window"]"#, #"["Center the window",123]"#
        ] {
            #expect(PlanSelection.parse(text, options: choices).isEmpty)
        }
    }

    @Test("A tie stays below the default threshold and invalid model output never passes")
    func score() throws {
        let tie = try #require(TokenScore.probability(of: 1, in: [10000, 10000, -.infinity]))
        #expect(tie == 0.5)
        #expect(tie < LocalControlModel.defaultThreshold)
        let clear = try #require(TokenScore.probability(of: 0, in: [-10000, -10010]))
        #expect(clear > 0.99)
        #expect(TokenScore.probability(of: 0, in: [1, 2]) == nil)
        #expect(TokenScore.probability(of: 0, in: [1, .nan]) == nil)
        #expect(TokenScore.probability(of: -1, in: [0]) == nil)
    }
}
