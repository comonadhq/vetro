import AgentHook
import Foundation

enum AgentHookProblem: Error, Equatable, Sendable {
    case settingsNotReadable
    case settingsNotWritten
    case settingsChanged
    case entryMissing
    case entryLeft
    case socketNotOpen
    case appNotInstalled
}

struct AgentHookChange: Equatable, Sendable {
    let file: URL
    let before: AgentHookSettings?
    let withoutVetro: AgentHookSettings?
    let after: AgentHookSettings

    var addedText: String {
        Self.text(of: after, notIn: withoutVetro)
    }

    var removedText: String {
        ((try? before?.ownTexts()) ?? []).joined(separator: "\n")
    }

    var isInTheFile: Bool {
        before == after
    }

    private static func text(of settings: AgentHookSettings, notIn other: AgentHookSettings?) -> String {
        let text = Array(String(bytes: settings.data, encoding: .utf8) ?? "")
        let rest = Array(other.flatMap { String(bytes: $0.data, encoding: .utf8) } ?? "")
        let start = zip(text, rest).prefix { $0 == $1 }.count
        let most = min(text.count, rest.count) - start
        let end = zip(text.reversed(), rest.reversed()).prefix(most).prefix { $0 == $1 }.count
        return String(text[start ..< text.count - end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct HostAgentHookFiles: Sendable {
    private static let empty = Data("{\n}\n".utf8)

    let helper: String

    func isOn(in file: URL) -> Bool {
        (try? read(file))??.isOn(helper: helper) == true
    }

    func turningOn(in file: URL) throws(AgentHookProblem) -> AgentHookChange {
        let before = try read(file)
        do {
            let clean = try before?.turningOff()
            let start = try clean ?? AgentHookSettings(Self.empty)
            return try AgentHookChange(
                file: file,
                before: before,
                withoutVetro: clean,
                after: start.turningOn(helper: helper)
            )
        } catch {
            throw .settingsNotReadable
        }
    }

    func turningOff(in file: URL) throws(AgentHookProblem) -> AgentHookChange? {
        guard let before = try read(file) else {
            return nil
        }
        do {
            let after = try before.turningOff()
            return after == before
                ? nil : AgentHookChange(file: file, before: before, withoutVetro: after, after: after)
        } catch {
            throw .settingsNotReadable
        }
    }

    func write(_ change: AgentHookChange) throws(AgentHookProblem) {
        guard try read(change.file) == change.before else {
            throw .settingsChanged
        }
        let target = change.file.resolvingSymlinksInPath()
        let path = target.path(percentEncoded: false)
        let mode = try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try change.after.data.write(to: target, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: mode ?? 0o600], ofItemAtPath: path)
        } catch {
            throw .settingsNotWritten
        }
    }

    private func read(_ file: URL) throws(AgentHookProblem) -> AgentHookSettings? {
        do {
            return try AgentHookSettings(Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw .settingsNotReadable
        }
    }
}
