import AskEngine
import CoreProtocol
import Foundation

private struct EncodableSkillFile: Encodable {
    let format: Int
    let id: String
    let name: String
    let summary: String
    let apps: [String: String]
    let permissions: [String]
    let tasks: [EncodableSkillTask]
}

private struct EncodableSkillTask: Encodable {
    let id: String
    let title: String
    let say: [String]
    let steps: [EncodableSkillStep]
}

private struct EncodableSkillStep: Encodable {
    let action: String
    var app: String?
    var name: String?
    var state: String?
    var text: String?
    var field: String?
    var direction: String?

    enum CodingKeys: String, CodingKey {
        case action = "do"
        case app, name, state, text, field, direction
    }
}

public enum SkillCompiler {
    private struct BuiltSteps {
        let apps: [String: String]
        let permissions: Set<Capability>
        let steps: [EncodableSkillStep]
        let referencedSlots: Set<String>
    }

    public static func compile(_ draft: SkillDraft) throws(SkillProblem) -> CompiledSkill {
        let name = try Skill.checked(draft.name)
        let id = try slug(from: name)
        guard !draft.steps.isEmpty, draft.steps.count <= SkillRecorderSession.maxSteps else {
            throw .step(name)
        }
        let slotMap = try buildSlotMap(draft.slots)
        let built = try buildSteps(draft.steps, slotMap: slotMap)
        let activeSlots = draft.slots.compactMap { slot -> SkillSlotDraft? in
            guard let mapped = slotMap[slot.id], built.referencedSlots.contains(mapped) else { return nil }
            return SkillSlotDraft(
                id: slot.id,
                name: mapped,
                fieldName: slot.fieldName,
                occurrenceCount: slot.occurrenceCount
            )
        }
        let phrase = try validatedTriggerPhrase(draft.triggerPhrase, slots: activeSlots)
        let payload = EncodableSkillFile(
            format: Skill.format,
            id: id,
            name: name,
            summary: boundedSummary(for: built.apps),
            apps: built.apps,
            permissions: built.permissions.map(\.rawValue).sorted(),
            tasks: [
                EncodableSkillTask(
                    id: slugFragment(from: name).isEmpty ? id : String(slugFragment(from: name).prefix(40)),
                    title: name,
                    say: [phrase],
                    steps: built.steps
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { throw .unreadable }
        let validated = try Skill(json: data)
        return CompiledSkill(
            skill: validated,
            jsonData: data,
            slots: activeSlots,
            triggerPhrase: phrase,
            skippedSensitiveCount: draft.skippedSensitiveCount
        )
    }

    private static func buildSlotMap(_ slots: [SkillSlotDraft]) throws(SkillProblem) -> [String: String] {
        var slotMap: [String: String] = [:]
        var usedNames: Set<String> = []
        for slot in slots {
            let clean = try validatedSlotName(slot.name)
            guard usedNames.insert(clean).inserted else { throw .phrase(slot.name) }
            slotMap[slot.id] = clean
        }
        return slotMap
    }

    private static func buildSteps(
        _ steps: [SkillDraftStep],
        slotMap: [String: String]
    ) throws(SkillProblem) -> BuiltSteps {
        var apps: [String: String] = [:]
        var permissions: Set<Capability> = []
        var encodedSteps: [EncodableSkillStep] = []
        var referencedSlots: Set<String> = []
        var activeBundleID: String?
        for step in steps {
            guard !ProtectedApps.isNeverAsked(step.appBundleID) else { throw .app(step.appBundleID) }
            if case let .openApp(bundleID, _) = step.action {
                activeBundleID = bundleID
            } else if let current = activeBundleID, current != step.appBundleID {
                throw .step(step.summary)
            } else {
                activeBundleID = step.appBundleID
            }
            apps[step.appBundleID] = try Skill.single(step.appName)
            let built = try encodeStep(step, slotMap: slotMap, referencedSlots: &referencedSlots)
            permissions.insert(built.capability)
            encodedSteps.append(built.step)
        }
        if apps.count > 1, let first = steps.first {
            guard case .openApp = first.action else { throw .step(first.summary) }
        }
        return BuiltSteps(apps: apps, permissions: permissions, steps: encodedSteps, referencedSlots: referencedSlots)
    }

    private static func encodeStep(
        _ step: SkillDraftStep,
        slotMap: [String: String],
        referencedSlots: inout Set<String>
    ) throws(SkillProblem) -> (capability: Capability, step: EncodableSkillStep) {
        switch step.action {
        case let .openApp(bundleID, _):
            return (.openApp, EncodableSkillStep(action: Capability.openApp.rawValue, app: bundleID))
        case let .press(name):
            return (.press, EncodableSkillStep(action: Capability.press.rawValue, name: name))
        case let .turnSwitch(name, on):
            let state = on ? "on" : "off"
            return (.turnSwitch, EncodableSkillStep(action: Capability.turnSwitch.rawValue, name: name, state: state))
        case let .typeSlot(slotID, field):
            guard let slotName = slotMap[slotID] else { throw .fixedText }
            referencedSlots.insert(slotName)
            let encoded = EncodableSkillStep(
                action: Capability.typeText.rawValue,
                text: "{\(slotName)}",
                field: field
            )
            return (.typeText, encoded)
        case let .scroll(down):
            let direction = down ? "down" : "up"
            return (.scroll, EncodableSkillStep(action: Capability.scroll.rawValue, direction: direction))
        }
    }

    private static func validatedTriggerPhrase(
        _ candidate: String,
        slots: [SkillSlotDraft]
    ) throws(SkillProblem) -> String {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = Set(slots.map(\.name))
        guard let parsed = Phrase(trimmed), Set(parsed.slots) == expected else {
            throw .phrase(candidate)
        }
        let sample = trimmed.replacing(/\{[a-z]{1,16}\}/, with: "value")
        guard WatchLearnCommand.parse(trimmed) == nil, WatchLearnCommand.parse(sample) == nil else {
            throw .phrase(candidate)
        }
        return trimmed
    }

    private static func validatedSlotName(_ raw: String) throws(SkillProblem) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.wholeMatch(of: /[a-z]{1,16}/) != nil else { throw .phrase(raw) }
        return clean
    }

    private static func boundedSummary(for apps: [String: String]) -> String {
        let full = "Recorded workflow for \(apps.values.sorted().joined(separator: ", "))"
        guard full.count > 160 else { return full }
        return String(full.prefix(159)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func slug(from name: String) throws(SkillProblem) -> String {
        let base = slugFragment(from: name)
        let suffix = base.isEmpty ? "workflow-\(stableHexHash(of: name))" : base
        let id = String(("learned-" + suffix).prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil else { throw .name(name) }
        return id
    }

    private static func stableHexHash(of text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let hex = String(hash, radix: 16, uppercase: false)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }

    private static func slugFragment(from name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .replacing(/[^a-z0-9]+/, with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

public enum WatchLearnCommand: Equatable, Sendable {
    case start
    case finish(name: String)
    case cancel

    public static func parse(_ text: String) -> Self? {
        let plain = FollowUp.withoutOpening(text)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        guard !plain.isEmpty, SpokenEntry(plain)?.isDefinite != true else { return nil }
        let lower = plain.lowercased()
        if [
            "watch this and learn", "watch me and learn", "learn this workflow",
            "start recording a skill", "start watching and learning"
        ].contains(lower) {
            return .start
        }
        if ["cancel recording", "stop learning", "forget this recording", "discard recording"].contains(lower) {
            return .cancel
        }
        let endVerb = /(?:done|stop watching|finish recording|finished)[, ]+(?:call it|name it|save(?: this)? as) (.+)/
        if let match = plain.wholeMatch(of: endVerb.ignoresCase()) {
            let name = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”.!?"))
            return name.isEmpty ? nil : .finish(name: name)
        }
        let savePattern = /save this(?: workflow| skill)? as (.+)/
        if let match = plain.wholeMatch(of: savePattern.ignoresCase()) {
            let name = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”.!?"))
            return name.isEmpty ? nil : .finish(name: name)
        }
        return nil
    }
}
