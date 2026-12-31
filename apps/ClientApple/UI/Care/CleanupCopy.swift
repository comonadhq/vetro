import CoreProtocol
import Foundation
import SwiftUI

enum CleanupCopy {
    static func bytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        formatter.allowedUnits = bytes == 0 ? .useGB : [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: Int64(min(CleanupSize.shown(bytes), UInt64(Int64.max))))
    }

    static func size(_ size: CleanupSize) -> Text {
        size.isPartial ? Text("At least \(bytes(size.bytes))") : Text(verbatim: bytes(size.bytes))
    }

    static func size(of kind: CleanupGroupKind, in model: CleanupModel) -> Text {
        let full = model.fullSize(of: kind)
        guard model.mark(of: kind) == .mixed else {
            return size(full)
        }
        return Text("\(bytes(model.chosenSize(of: kind).bytes)) of \(bytes(full.bytes))")
    }

    static func name(of kind: CleanupGroupKind) -> LocalizedStringResource {
        switch kind {
        case .cachesAndLogs: "Caches and Logs"
        case .buildData: "Build Data"
        case .packageCaches: "Package Caches"
        case .deviceSupport: "Xcode Device Files"
        case .simulators: "Simulators"
        case .trash: "Trash"
        case .oldInstallers: "Old Installers"
        case .appLeftovers: "App Leftovers"
        case .otherCaches: "Other Caches"
        case .largeFiles: "Large Files"
        }
    }

    static func names(of kinds: [CleanupGroupKind]) -> String {
        kinds.map { String(localized: name(of: $0)) }.formatted(.list(type: .and))
    }

    static func loss(of kind: CleanupGroupKind) -> LocalizedStringResource {
        switch kind {
        case .cachesAndLogs: "Apps can open slower one time. Old logs go away."
        case .buildData: "The next build takes longer. Old build logs and test results go away."
        case .packageCaches: "Developer tools download them again. This needs the internet."
        case .deviceSupport: "Xcode copies them again when a device with the same version connects."
        case .simulators: "You lose each simulator, with its apps and data."
        case .trash: "You cannot get these items back. Items from iCloud and other disks stay."
        case .oldInstallers: "Disk images and packages in Downloads, older than 30 days."
        case .appLeftovers: "Settings and files of apps that are not on this Mac."
        case .otherCaches: "Some tools keep their only copy of files here. You select each folder."
        case .largeFiles: "Other files of 250 MB or more. You select each file."
        }
    }

    static func problem(_ problem: CleanupProblem) -> LocalizedStringResource {
        switch problem {
        case .notSent: "The Mac did not get the request. Try again."
        case .noAnswer: "The Mac gave no answer."
        case .locked: "Vetro was locked before the cleaning started, so nothing was deleted. Scan again."
        case .macLocked: "The Mac is locked, so nothing was deleted. Unlock it, then scan again."
        case .refused(.refusedViewOnly): ControlRefusal.text
        case .refused(.failed): "The Mac could not finish this. Try again."
        case .refused: "The Mac is not ready for this. Wait a moment, then try again."
        }
    }

    static func movedLine(_ model: CleanupModel) -> LocalizedStringResource {
        CleanupQuestion(model)?.deletes == false
            ? "You get this space when you empty the Trash."
            : "And \(bytes(model.movedSize.bytes)) goes to the Trash. Empty it to get that space too."
    }

    static func mainButton(_ model: CleanupModel) -> LocalizedStringResource {
        let freed = model.freedSize.bytes
        let moved = model.movedSize.bytes
        if freed > 0 {
            return "Free Up \(bytes(freed))"
        }
        return moved > 0 ? "Move \(bytes(moved)) to Trash" : "Free Up Space"
    }
}

enum CleanupSection: CaseIterable, Identifiable, Sendable {
    case madeAgain
    case deleted
    case movedToTrash

    var id: Self {
        self
    }

    init(_ kind: CleanupGroupKind) {
        self = switch kind {
        case .cachesAndLogs, .buildData, .packageCaches, .deviceSupport: .madeAgain
        case .simulators, .trash: .deleted
        case .oldInstallers, .appLeftovers, .otherCaches, .largeFiles: .movedToTrash
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .madeAgain: "Apps Make These Again"
        case .deleted: "Deleted for Good"
        case .movedToTrash: "Moved to the Trash"
        }
    }

    var footer: LocalizedStringResource? {
        switch self {
        case .madeAgain: "Your documents, photos, mail and iCloud files are not in these groups."
        case .deleted: nil
        case .movedToTrash: "These files use disk space until you empty the Trash."
        }
    }
}

struct CleanupQuestion: Equatable, Identifiable, Sendable {
    let selection: CleanupSelection
    let kinds: [CleanupGroupKind]
    let freed: CleanupSize
    let moved: CleanupSize

    var id: [CleanupGroupKind] {
        kinds
    }

    init?(_ model: CleanupModel) {
        guard let selection = model.selection else {
            return nil
        }
        self.selection = selection
        kinds = model.chosenKinds
        freed = model.freedSize
        moved = model.movedSize
    }

    var deletes: Bool {
        kinds.contains { $0.ending == .deleted }
    }

    func title(macName: String) -> LocalizedStringResource {
        deletes
            ? "Delete \(CleanupCopy.bytes(freed.bytes)) from \(macName)?"
            : "Move \(CleanupCopy.bytes(moved.bytes)) to the Trash?"
    }

    var message: String {
        let order: [CleanupSection] = [.deleted, .madeAgain, .movedToTrash]
        return order.compactMap { section -> String? in
            let names = kinds.filter { CleanupSection($0) == section }
            guard !names.isEmpty else {
                return nil
            }
            let title = section == .movedToTrash && deletes
                ? String(localized: "\(CleanupCopy.bytes(moved.bytes)) moves to the Trash.")
                : String(localized: section.title)
            return "\(title)\n\(CleanupCopy.names(of: names))"
        }
        .joined(separator: "\n\n")
    }
}
