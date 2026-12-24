import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Cleanup Model")
struct CleanupModelTests {
    @Test("At the start only groups that apps make again are on [control:client-clean-first-choice]")
    func firstChoice() throws {
        let model = try CleanupSamples.model()
        for kind in CleanupGroupKind.allCases {
            #expect(model.mark(of: kind) == (kind.appsMakeItAgain ? .on : .off), "\(kind)")
        }
        #expect(model.freedSize.bytes == 3 * 3000)
        #expect(model.movedSize.bytes == 0)
    }

    @Test("A person turns groups and single items on and off [control:client-clean-choice]")
    func choices() throws {
        var model = try CleanupSamples.model()
        model.toggle(0, in: .cachesAndLogs)
        #expect(model.mark(of: .cachesAndLogs) == .mixed)
        #expect(model.chosenSize(of: .cachesAndLogs).bytes == 1000)
        model.toggle(.cachesAndLogs)
        #expect(model.mark(of: .cachesAndLogs) == .on)
        model.toggle(.cachesAndLogs)
        #expect(model.mark(of: .cachesAndLogs) == .off)
        model.toggle(1, in: .largeFiles)

        #expect(model.movedSize.bytes == 1000)
        #expect(try model.selection == CleanupSelection([
            CleanupChoice(kind: .buildData, itemIndexes: [0, 1]),
            CleanupChoice(kind: .packageCaches, itemIndexes: [0, 1]),
            CleanupChoice(kind: .largeFiles, itemIndexes: [1])
        ]))
    }

    @Test("A new scan keeps the choices by path, and a new item is on only when its group is on")
    func newScanKeepsChoices() throws {
        var model = try CleanupSamples.model()
        model.toggle(0, in: .cachesAndLogs)
        model.toggle(.buildData)
        model.toggle(1, in: .trash)
        model.startScan()
        for kind in [CleanupGroupKind.cachesAndLogs, .buildData, .trash] {
            try model.receive(.group(CleanupSamples.group(kind, names: ["new", "a", "b"])))
        }
        #expect(model.chosen[.cachesAndLogs] == [0, 2])
        #expect(model.chosen[.buildData]?.isEmpty == true)
        #expect(model.chosen[.trash] == [2])
    }

    @Test("A group that the Mac sends two times counts one time")
    func repeatedGroupCountsOneTime() throws {
        var model = CleanupModel()
        model.startScan()
        let group = try CleanupSamples.group(.cachesAndLogs)
        model.receive(.group(group))
        model.toggle(0, in: .cachesAndLogs)
        model.receive(.group(group))
        #expect(model.groups.count == 1)
        #expect(model.chosen[.cachesAndLogs] == [1])
        #expect(model.freedSize.bytes == 1000)
    }

    @Test("A tap on the circle of Large Files never selects all of them")
    func largeFilesNeedTheirOwnTap() throws {
        var model = try CleanupSamples.model()
        model.toggle(1, in: .largeFiles)
        model.toggle(.largeFiles)
        #expect(model.mark(of: .largeFiles) == .off)
        model.toggle(.largeFiles)
        #expect(model.mark(of: .largeFiles) == .off)
    }

    @Test("The choice stays after a clean, and for an item that one scan skipped")
    func choiceIsNotForgotten() throws {
        var model = try CleanupSamples.model()
        model.toggle(0, in: .cachesAndLogs)
        model.startCleaning()
        try model.finish(CleanupSamples.result(freed: 1, moved: 0, grown: 1))
        for names in [["a", "b"], ["b"], ["a", "b"]] {
            model.startScan()
            try model.receive(.group(CleanupSamples.group(.cachesAndLogs, names: names)))
            #expect(model.chosen[.cachesAndLogs] == [names.count - 1])
        }
    }

    @Test("A scan that ended early names the groups with no answer and does not say that the Mac is clean")
    func unfinishedGroupsHaveAName() throws {
        let disk = try CleanupDiskSpace(availableBytes: 1, totalBytes: 2)
        var stopped = CleanupModel()
        stopped.startScan()
        try stopped.receive(.group(CleanupGroup(
            kind: .cachesAndLogs,
            content: .found(CleanupFindings(items: [], didStopEarly: true))
        )))
        stopped.receive(.ready(previewID: UUID(), disk: disk))
        #expect(stopped.kindsLeftOut == CleanupGroupKind.allCases)
        #expect(CleanupSpeech.value(for: stopped) == "0 GB")

        var clean = CleanupModel()
        clean.startScan()
        for kind in CleanupGroupKind.allCases {
            try clean.receive(.group(CleanupGroup(kind: kind, content: .found(CleanupFindings(items: [])))))
        }
        clean.receive(.ready(previewID: UUID(), disk: disk))
        #expect(CleanupSpeech.value(for: clean) == "Nothing to Clear")
    }

    @Test("A result that comes after the time limit still shows")
    func lateResultShows() throws {
        let result = try CleanupSamples.result(freed: 1, moved: 0, grown: 1)
        var model = try CleanupSamples.model()
        model.startCleaning()
        model.fail(.noAnswer)
        model.finish(result)
        #expect(model.phase == .finished(result))

        var scan = CleanupModel()
        scan.startScan()
        scan.fail(.noAnswer)
        scan.finish(result)
        #expect(scan.phase == .failed(.noAnswer))
    }

    @Test("The main button waits for the three usual groups, and an old scan takes no choice")
    func phases() throws {
        var model = CleanupModel()
        model.startScan()
        #expect(!model.hasUsualGroups)
        for kind in [CleanupGroupKind.cachesAndLogs, .buildData, .packageCaches] {
            try model.receive(.group(CleanupSamples.group(kind)))
        }
        #expect(model.hasUsualGroups)
        #expect(model.kindsLeftOut.isEmpty)
        try model.receive(.ready(previewID: UUID(), disk: CleanupDiskSpace(availableBytes: 1, totalBytes: 2)))
        #expect(model.kindsLeftOut.count == 6)
        model.ageOut()
        let before = model.chosen
        model.toggle(.cachesAndLogs)
        #expect(model.phase == .tooOld)
        #expect(model.chosen == before)
    }

    @Test("A group with no items and nothing skipped does not show")
    func emptyGroupsDoNotShow() throws {
        var model = CleanupModel()
        model.startScan()
        try model.receive(.group(CleanupGroup(kind: .buildData, content: .found(CleanupFindings(items: [])))))
        try model.receive(.group(CleanupGroup(kind: .packageCaches, content: .found(CleanupFindings(
            items: [],
            skipped: [CareSkippedEntry(path: "~/.npm/_cacache", reason: .inUse)]
        )))))
        model.receive(.group(CleanupGroup(kind: .trash, content: .needsFullDiskAccess)))
        #expect(model.shownGroups.map(\.kind) == [.packageCaches])
        #expect(model.kindsWithNoAccess == [.trash])
    }

    @Test("The texts name sizes, losses and the end of each choice [control:client-clean-texts]")
    func texts() throws {
        var model = try CleanupSamples.model(bytes: [2_000_000_000, 1_000_000_000])
        #expect(CleanupSpeech.value(for: model) == "About 9 GB")
        #expect(String(localized: CleanupCopy.mainButton(model)) == "Free Up 9 GB")
        model.toggle(.oldInstallers)
        model.toggle(.trash)
        let question = try #require(CleanupQuestion(model))
        let madeAgain = ["Caches and Logs", "Build Data", "Package Caches"].formatted(.list(type: .and))
        #expect(String(localized: question.title(macName: "Studio Mac")) == "Delete 12 GB from Studio Mac?")
        #expect(question.message == """
        Deleted for Good
        Trash

        Apps Make These Again
        \(madeAgain)

        3 GB moves to the Trash.
        Old Installers
        """)

        for kind in [CleanupGroupKind.trash, .cachesAndLogs, .buildData, .packageCaches] {
            model.toggle(kind)
        }
        let move = try #require(CleanupQuestion(model))
        #expect(!move.deletes)
        #expect(String(localized: move.title(macName: "Studio Mac")) == "Move 3 GB to the Trash?")
        #expect(String(localized: CleanupCopy.mainButton(model)) == "Move 3 GB to Trash")
        #expect(CleanupSpeech.value(for: model) == "0 GB")
        model.toggle(.oldInstallers)
        #expect(CleanupSpeech.value(for: model) == "Nothing Selected")
        #expect(CleanupQuestion(model) == nil)
    }

    @Test("The result tells freed space, moved files and a late change of the free space [control:client-clean-result]")
    func resultTexts() throws {
        var model = try CleanupSamples.model()
        model.startCleaning()
        try model.finish(CleanupSamples.result(freed: 12_000_000_000, moved: 3_000_000_000, grown: 12_000_000_000))
        #expect(CleanupSpeech.value(for: model) == "12 GB")
        #expect(CleanupSpeech.notes(for: model) == ["The Mac has 112 GB free now. Before, it had 100 GB."])
        #expect(model.isComplete)

        var late = try CleanupSamples.model()
        late.startCleaning()
        try late.finish(CleanupSamples.result(freed: 12_000_000_000, moved: 0, grown: 1_000_000_000, kept: 2))
        #expect(CleanupSpeech.notes(for: late).last == "macOS can take some time to free all of this space.")
        #expect(!late.isComplete)
        #expect(CleanupSpeech.announcement(for: late.phase, model: late)?.contains("2 items stay on the Mac.") == true)

        var moved = try CleanupSamples.model()
        moved.startCleaning()
        try moved.finish(CleanupSamples.result(freed: 0, moved: 3_000_000_000, grown: 0))
        #expect(String(localized: CleanupSpeech.caption(for: moved)) == "Moved to the Trash")
        #expect(CleanupSpeech.value(for: moved) == "3 GB")
        #expect(CleanupSpeech.notes(for: moved).isEmpty)
    }
}

enum CleanupSamples {
    static func group(
        _ kind: CleanupGroupKind,
        names: [String] = ["a", "b"],
        bytes: [UInt64] = [2000, 1000]
    ) throws -> CleanupGroup {
        let items = try names.enumerated().map { index, name in
            try CleanupItem(
                path: "~/\(kind.rawValue)/\(name)",
                sizeBytes: bytes[index % bytes.count],
                changedAtSeconds: 1_700_000_000
            )
        }
        return try CleanupGroup(kind: kind, content: .found(CleanupFindings(items: items)))
    }

    static func model(bytes: [UInt64] = [2000, 1000]) throws -> CleanupModel {
        var model = CleanupModel()
        model.startScan()
        for kind in CleanupGroupKind.allCases {
            try model.receive(.group(group(kind, bytes: bytes)))
        }
        try model.receive(.ready(previewID: UUID(), disk: CleanupDiskSpace(availableBytes: 1, totalBytes: 2)))
        return model
    }

    static func result(freed: UInt64, moved: UInt64, grown: UInt64, kept: Int = 0) throws -> CleanupResult {
        var groups: [CleanupGroupResult] = []
        if freed > 0 {
            try groups.append(CleanupGroupResult(
                kind: .cachesAndLogs,
                removedCount: 1,
                removedBytes: freed,
                kept: (0 ..< kept).map { try CareSkippedEntry(path: "~/kept/\($0)", reason: .inUse) }
            ))
        }
        if moved > 0 {
            try groups.append(CleanupGroupResult(kind: .largeFiles, removedCount: 1, removedBytes: moved))
        }
        return try CleanupResult(
            previewID: UUID(),
            end: .finished,
            groups: groups,
            diskBefore: CleanupDiskSpace(availableBytes: 100_000_000_000, totalBytes: 500_000_000_000),
            diskAfter: CleanupDiskSpace(availableBytes: 100_000_000_000 + grown, totalBytes: 500_000_000_000)
        )
    }
}
