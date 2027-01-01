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

    @Test(
        "Each large file and each unknown cache needs its own tap [control:client-clean-own-tap]",
        arguments: [CleanupGroupKind.largeFiles, .otherCaches]
    )
    func itemNeedsItsOwnTap(kind: CleanupGroupKind) throws {
        var model = try CleanupSamples.model()
        #expect(model.mark(of: kind) == .off)
        model.toggle(kind)
        #expect(model.mark(of: kind) == .off)
        model.toggle(1, in: kind)
        #expect(model.chosen[kind] == [1])
        model.toggle(kind)
        #expect(model.mark(of: kind) == .off)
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
        #expect(model.kindsLeftOut == [
            .deviceSupport, .simulators, .trash, .oldInstallers, .appLeftovers, .otherCaches, .largeFiles
        ])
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

    @Test("Each group says what goes or what the person loses [control:client-clean-loss]")
    func losses() {
        #expect(CleanupGroupKind.allCases.map { String(localized: CleanupCopy.loss(of: $0)) } == [
            "Apps may open more slowly the next time. Old logs are deleted.",
            "The next build takes longer. Old build logs and test results go away.",
            "Developer tools download them again. This needs the internet.",
            "Xcode copies them again when a device with the same version connects.",
            "You lose each simulator, with its apps and data.",
            "You can’t get these items back. Items from iCloud and other disks stay.",
            "Disk images and packages in Downloads, older than 30 days.",
            "Settings and files of apps that aren’t on this Mac.",
            "Some tools keep their only copy of files here. You select each folder.",
            "Other files of 250 MB or more. You select each file."
        ])
    }

    @Test("The result tells freed space, moved files and a late change of the free space [control:client-clean-result]")
    func resultTexts() throws {
        var model = try CleanupSamples.model()
        model.startCleaning()
        try model.finish(CleanupSamples.result(freed: 12_000_000_000, moved: 3_000_000_000, grown: 12_000_000_000))
        #expect(CleanupSpeech.value(for: model) == "12 GB")
        #expect(CleanupSpeech.notes(for: model).isEmpty)
        #expect(freeSpace(in: model) == "The Mac has 112 GB free now. Before, it had 100 GB.")
        #expect(model.isComplete)

        var late = try CleanupSamples.model()
        late.startCleaning()
        try late.finish(CleanupSamples.result(freed: 12_000_000_000, moved: 0, grown: 1_000_000_000, kept: 2))
        guard case let .finished(result) = late.phase else {
            Issue.record("Expected a result")
            return
        }
        #expect(result.isSpaceLate)
        #expect(!late.isComplete)
        #expect(CleanupSpeech.announcement(for: late.phase, model: late)?.contains("2 items stay on the Mac.") == true)

        var moved = try CleanupSamples.model()
        moved.startCleaning()
        try moved.finish(CleanupSamples.result(freed: 0, moved: 3_000_000_000, grown: 0))
        #expect(String(localized: CleanupSpeech.caption(for: moved)) == "Moved to the Trash")
        #expect(CleanupSpeech.value(for: moved) == "3 GB")
        #expect(freeSpace(in: moved) == nil)

        var large = try CleanupSamples.model()
        large.startCleaning()
        try large.finish(CleanupSamples.result(freed: 12_000_000_000, moved: 0, grown: 12_000_000_000, terabytes: 2))
        #expect(freeSpace(in: large) == "1.4 TB free of 2 TB")
    }

    private func freeSpace(in model: CleanupModel) -> String? {
        guard case let .finished(result) = model.phase else {
            return nil
        }
        return result.freeSpace.map { String(localized: $0) }
    }
}

extension CleanupModelTests {
    @Test("Large sizes have one decimal, and each sum agrees with its parts [control:client-clean-sizes]")
    func sizesAgree() throws {
        let texts: [(UInt64, String)] = [
            (12_449_000_000, "12.4 GB"), (212_000_000_000, "212 GB"), (1_423_000_000_000, "1.4 TB"),
            (4_214_000_000, "4.21 GB"), (452_340_000, "452.3 MB"), (0, "0 GB")
        ]
        for (bytes, text) in texts {
            #expect(CleanupCopy.bytes(bytes) == text)
        }
        #expect(CleanupSize.shown(.max) <= UInt64(Int64.max))

        var model = CleanupModel()
        model.startScan()
        try model.receive(.group(CleanupSamples.group(.cachesAndLogs, names: ["a"], bytes: [10_040_000_000])))
        try model.receive(.group(CleanupSamples.group(.buildData, names: ["b"], bytes: [10_040_000_000])))
        try model.receive(.group(CleanupSamples.group(.packageCaches, names: ["c"], bytes: [10_040_000_000])))
        #expect(CleanupCopy.bytes(model.chosenSize(of: .buildData).bytes) == "10 GB")
        #expect(CleanupSpeech.value(for: model) == "About 30 GB")
        #expect(String(localized: CleanupCopy.mainButton(model)) == "Free Up 30 GB")

        let kinds = [CleanupGroupKind.cachesAndLogs, .buildData, .packageCaches]
        model.startCleaning()
        for (index, kind) in kinds.enumerated() {
            for groups in index ... index + 1 {
                try model.receive(CleanupProgress(
                    kind: kind,
                    doneItems: UInt32(groups),
                    totalItems: 3,
                    removedBytes: UInt64(groups) * 10_040_000_000
                ))
            }
        }
        #expect(CleanupSpeech.value(for: model) == "30 GB")

        var small = CleanupModel()
        small.startScan()
        let names = (1 ... 7).map(String.init)
        try small.receive(.group(CleanupSamples.group(.cachesAndLogs, names: names, bytes: [4096])))
        #expect(CleanupCopy.bytes(small.fullSize(of: .cachesAndLogs).bytes) == "28 KB")
    }

    @Test("A cache has the name of its tool, and the path stays on the second line [control:client-clean-tool-names]")
    func toolsHaveNames() throws {
        let npm = try CleanupItem(path: "~/.npm/_cacache", sizeBytes: 1, changedAtSeconds: 1, fingerprint: 1)
        #expect(npm.name == "npm" && npm.place == "~/.npm/_cacache")
        let go = try CleanupItem(path: "~/go/pkg/mod", sizeBytes: 1, changedAtSeconds: 1, fingerprint: 1)
        #expect(go.name == "Go" && go.place == "~/go/pkg/mod")
        let other = try CleanupItem(
            path: "~/Library/Caches/com.example.music",
            sizeBytes: 1,
            changedAtSeconds: 1,
            fingerprint: 1
        )
        #expect(other.name == "com.example.music" && other.place == "~/Library/Caches")
        #expect(CleanupItem.name(of: "~/Library/Caches/pip") == "pip")
        let cargo = try CareSkippedEntry(path: "~/.cargo/git/db", reason: .inUse)
        #expect(cargo.cleanupDetail.hasPrefix("~/.cargo/git/db\n"))
        let music = try CareSkippedEntry(path: "~/Library/Caches/com.example.music", reason: .inUse)
        #expect(cargo.cleanupDetail.hasSuffix("\n\(music.cleanupDetail)"))
    }

    @Test("A folder with programs has its own reason in the list of skipped items")
    func programsHaveAReason() throws {
        let java = try CareSkippedEntry(path: "~/Library/Caches/Coursier", reason: .holdsPrograms)
        #expect(java.cleanupDetail == "Contains programs")
    }

    @Test(
        "A new item with an old path is off, and the same item stays on [control:client-clean-exact-item]",
        arguments: CleanupGroupKind.allCases.filter { !$0.appsMakeItAgain }
    )
    func choiceBelongsToOneItem(kind: CleanupGroupKind) throws {
        var model = try CleanupSamples.model()
        model.toggle(0, in: kind)
        model.toggle(1, in: kind)
        model.startCleaning()
        try model.finish(CleanupSamples.result(freed: 1, moved: 0, grown: 1))
        model.startScan()
        try model.receive(.group(CleanupSamples.group(kind, fingerprint: 2)))
        #expect(model.mark(of: kind) == .off)

        model.toggle(1, in: kind)
        model.clear()
        model.startScan()
        try model.receive(.group(CleanupSamples.group(kind, fingerprint: 2)))
        #expect(model.chosen[kind] == [1])
    }

    @Test("A cache that a person turned off stays off when its content changes")
    func cacheStaysOff() throws {
        var model = try CleanupSamples.model()
        model.toggle(0, in: .packageCaches)
        model.startScan()
        try model.receive(.group(CleanupSamples.group(.packageCaches, fingerprint: 2)))
        #expect(model.chosen[.packageCaches] == [1])
    }

    @Test("While the Mac removes files, the page names the present group [control:client-clean-present-group]")
    func presentGroupShows() throws {
        var model = try CleanupSamples.model()
        #expect(model.presentKind == nil)
        model.startCleaning()
        #expect(model.presentKind == nil)
        try model.receive(CleanupProgress(kind: .packageCaches, doneItems: 1, totalItems: 6, removedBytes: 5))
        #expect(model.presentKind == .packageCaches)
        try model.finish(CleanupSamples.result(freed: 1, moved: 0, grown: 1))
        #expect(model.presentKind == nil)
    }
}

enum CleanupSamples {
    static func group(
        _ kind: CleanupGroupKind,
        names: [String] = ["a", "b"],
        bytes: [UInt64] = [2000, 1000],
        fingerprint: UInt64 = 1
    ) throws -> CleanupGroup {
        let items = try names.enumerated().map { index, name in
            try CleanupItem(
                path: "~/\(kind.rawValue)/\(name)",
                sizeBytes: bytes[index % bytes.count],
                changedAtSeconds: 1_700_000_000,
                fingerprint: fingerprint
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

    static func result(
        freed: UInt64,
        moved: UInt64,
        grown: UInt64,
        kept: Int = 0,
        terabytes: UInt64? = nil
    ) throws -> CleanupResult {
        let total = terabytes.map { $0 * 1_000_000_000_000 } ?? 500_000_000_000
        let free: UInt64 = terabytes == nil ? 100_000_000_000 : 1_423_000_000_000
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
            diskBefore: CleanupDiskSpace(availableBytes: free, totalBytes: total),
            diskAfter: CleanupDiskSpace(availableBytes: free + grown, totalBytes: total)
        )
    }
}
