import AskEngine
import CoreProtocol
import Foundation

public struct SkillDemonstrationEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case openApp
        case press(name: String)
        case turnSwitch(name: String, on: Bool)
        case typeText(field: String?, text: String)
        case scroll(down: Bool)
    }

    public let appBundleID: String
    public let appName: String
    public let kind: Kind
    public let isHardwareInput: Bool
    public let isSecureField: Bool
    public let isIncremental: Bool
    public let typingSessionID: UUID?
    public let timestamp: ContinuousClock.Instant

    public init(
        appBundleID: String,
        appName: String,
        kind: Kind,
        isHardwareInput: Bool,
        isSecureField: Bool = false,
        isIncremental: Bool = false,
        typingSessionID: UUID? = nil,
        timestamp: ContinuousClock.Instant = .now
    ) {
        self.appBundleID = appBundleID
        self.appName = appName
        self.kind = kind
        self.isHardwareInput = isHardwareInput
        self.isSecureField = isSecureField
        self.isIncremental = isIncremental
        self.typingSessionID = typingSessionID
        self.timestamp = timestamp
    }
}

public enum SkillRecordingOutcome: Equatable, Sendable {
    case recorded
    case skippedSynthetic
    case skippedProtectedApp
    case skippedSecureField
    case skippedGuardedControl
    case skippedSlotLimit
    case skippedStepLimit
}

public struct SkillSlotDraft: Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public let fieldName: String?
    public let occurrenceCount: Int

    public init(id: String, name: String, fieldName: String?, occurrenceCount: Int) {
        self.id = id
        self.name = name
        self.fieldName = fieldName
        self.occurrenceCount = occurrenceCount
    }
}

public struct SkillDraftStep: Equatable, Identifiable, Sendable {
    public enum Action: Equatable, Sendable {
        case openApp(bundleID: String, appName: String)
        case press(name: String)
        case turnSwitch(name: String, on: Bool)
        case typeSlot(slotID: String, field: String?)
        case scroll(down: Bool)
    }

    public let id: UUID
    public let appBundleID: String
    public let appName: String
    public var action: Action

    public init(id: UUID = UUID(), appBundleID: String, appName: String, action: Action) {
        self.id = id
        self.appBundleID = appBundleID
        self.appName = appName
        self.action = action
    }

    public var summary: String {
        switch action {
        case let .openApp(_, appName): "Open \(appName)"
        case let .press(name): "Click \(name)"
        case let .turnSwitch(name, on): "\(on ? "Turn on" : "Turn off") \(name)"
        case let .typeSlot(slotID, field):
            field.map { "Type {\(slotID)} into \($0)" } ?? "Type {\(slotID)}"
        case let .scroll(down): down ? "Scroll down" : "Scroll up"
        }
    }
}

public struct SkillDraft: Equatable, Sendable {
    public var name: String
    public var triggerPhrase: String
    public var steps: [SkillDraftStep]
    public var slots: [SkillSlotDraft]
    public let skippedProtectedCount: Int
    public let skippedSecureCount: Int
    public let skippedGuardedCount: Int
    public let skippedSlotLimitCount: Int

    public init(
        name: String,
        triggerPhrase: String,
        steps: [SkillDraftStep],
        slots: [SkillSlotDraft],
        skippedProtectedCount: Int = 0,
        skippedSecureCount: Int = 0,
        skippedGuardedCount: Int = 0,
        skippedSlotLimitCount: Int = 0
    ) {
        self.name = name
        self.triggerPhrase = triggerPhrase
        self.steps = steps
        self.slots = slots
        self.skippedProtectedCount = skippedProtectedCount
        self.skippedSecureCount = skippedSecureCount
        self.skippedGuardedCount = skippedGuardedCount
        self.skippedSlotLimitCount = skippedSlotLimitCount
    }

    public var skippedSensitiveCount: Int {
        skippedProtectedCount + skippedSecureCount + skippedGuardedCount
    }
}

public struct CompiledSkill: Equatable, Sendable {
    public let skill: Skill
    public let jsonData: Data
    public let slots: [SkillSlotDraft]
    public let triggerPhrase: String
    public let skippedSensitiveCount: Int
}

public struct SkillRecorderSession: Sendable {
    public static let maxSteps = 8
    public static let maxSlots = 3
    private static let scrollCoalesceWindow = Duration.milliseconds(600)

    private struct RecordedItem: Sendable {
        let appBundleID: String
        let appName: String
        var kind: SkillDemonstrationEvent.Kind
        var typingSessionID: UUID?
        var timestamp: ContinuousClock.Instant
    }

    private struct SlotAccumulator {
        var literalToSlotID: [String: String] = [:]
        var slotCounts: [String: Int] = [:]
        var slotFields: [String: String] = [:]
        var slotOrder: [String] = []

        mutating func slotID(for text: String, field: String?) -> String? {
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let slotID: String
            if !normalized.isEmpty, let existing = literalToSlotID[normalized] {
                slotID = existing
            } else {
                guard slotOrder.count < SkillRecorderSession.maxSlots else { return nil }
                let candidate = SkillRecorderSession.uniqueSlotName(for: field, existing: Set(slotOrder))
                slotID = candidate
                slotOrder.append(candidate)
                if let field { slotFields[candidate] = field }
                if !normalized.isEmpty { literalToSlotID[normalized] = candidate }
            }
            slotCounts[slotID, default: 0] += 1
            return slotID
        }

        var drafts: [SkillSlotDraft] {
            slotOrder.map { id in
                SkillSlotDraft(
                    id: id,
                    name: id,
                    fieldName: slotFields[id],
                    occurrenceCount: slotCounts[id] ?? 1
                )
            }
        }
    }

    private var items: [RecordedItem] = []
    public private(set) var skippedSyntheticCount = 0
    public private(set) var skippedProtectedCount = 0
    public private(set) var skippedSecureCount = 0
    public private(set) var skippedGuardedCount = 0
    public private(set) var skippedSlotLimitCount = 0

    public var eventCount: Int { items.count }

    public init() {}

    public mutating func recordSkippedSynthetic() { skippedSyntheticCount += 1 }
    public mutating func recordSkippedProtected() { skippedProtectedCount += 1 }
    public mutating func recordSkippedSecure() { skippedSecureCount += 1 }

    public mutating func clearTyping(sessionID: UUID) {
        if let last = items.last, last.typingSessionID == sessionID, case .typeText = last.kind {
            items.removeLast()
        }
    }

    public mutating func dropLastTypedCharacter(sessionID: UUID) {
        guard let last = items.last,
              last.typingSessionID == sessionID,
              case let .typeText(field, text) = last.kind
        else { return }
        var updated = text
        if !updated.isEmpty { updated.removeLast() }
        if updated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.removeLast()
        } else {
            items[items.count - 1].kind = .typeText(field: field, text: updated)
        }
    }

    @discardableResult
    public mutating func record(
        _ event: SkillDemonstrationEvent,
        permitsApp: (String) -> Bool = { _ in true }
    ) -> SkillRecordingOutcome {
        guard event.isHardwareInput else {
            skippedSyntheticCount += 1
            return .skippedSynthetic
        }
        guard !event.appBundleID.isEmpty,
              event.appBundleID.wholeMatch(of: /[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/) != nil,
              !ProtectedApps.isNeverAsked(event.appBundleID),
              (try? Skill.single(event.appName)) != nil,
              permitsApp(event.appBundleID)
        else {
            skippedProtectedCount += 1
            return .skippedProtectedApp
        }
        guard !event.isSecureField else {
            skippedSecureCount += 1
            return .skippedSecureField
        }
        guard Self.isRecordable(event.kind) else {
            skippedGuardedCount += 1
            return .skippedGuardedControl
        }
        if exceedsSlotLimit(adding: event) {
            skippedSlotLimitCount += 1
            return .skippedSlotLimit
        }
        if coalesceIfPossible(event) { return .recorded }
        guard items.count < Self.maxSteps else { return .skippedStepLimit }
        items.append(RecordedItem(
            appBundleID: event.appBundleID,
            appName: event.appName,
            kind: event.kind,
            typingSessionID: event.typingSessionID,
            timestamp: event.timestamp
        ))
        return .recorded
    }

    public func makeDraft(named rawName: String) -> SkillDraft {
        let cleanName = Self.sanitizedDisplayName(rawName)
        var slotBuilder = SlotAccumulator()
        var steps: [SkillDraftStep] = []
        for item in items {
            guard let action = Self.draftAction(for: item, slots: &slotBuilder) else { continue }
            steps.append(SkillDraftStep(appBundleID: item.appBundleID, appName: item.appName, action: action))
        }
        let slots = slotBuilder.drafts
        let phrase = Self.defaultTriggerPhrase(name: cleanName, slots: slots)
        return SkillDraft(
            name: cleanName,
            triggerPhrase: phrase,
            steps: steps,
            slots: slots,
            skippedProtectedCount: skippedProtectedCount,
            skippedSecureCount: skippedSecureCount,
            skippedGuardedCount: skippedGuardedCount,
            skippedSlotLimitCount: skippedSlotLimitCount
        )
    }

    private func exceedsSlotLimit(adding event: SkillDemonstrationEvent) -> Bool {
        guard case let .typeText(field, text) = event.kind else { return false }
        var simulated = items
        if let last = simulated.last, last.appBundleID == event.appBundleID,
           last.typingSessionID == event.typingSessionID,
           case let .typeText(prevField, prevText) = last.kind, prevField == field {
            let combined = event.isIncremental ? prevText + text : text
            simulated[simulated.count - 1].kind = .typeText(field: field, text: combined)
        } else {
            simulated.append(RecordedItem(
                appBundleID: event.appBundleID,
                appName: event.appName,
                kind: event.kind,
                typingSessionID: event.typingSessionID,
                timestamp: event.timestamp
            ))
        }
        var builder = SlotAccumulator()
        for item in simulated {
            if case let .typeText(existingField, existingText) = item.kind {
                guard builder.slotID(for: existingText, field: existingField) != nil else { return true }
            }
        }
        return false
    }

    private static func draftAction(
        for item: RecordedItem,
        slots: inout SlotAccumulator
    ) -> SkillDraftStep.Action? {
        switch item.kind {
        case .openApp: .openApp(bundleID: item.appBundleID, appName: item.appName)
        case let .press(name): .press(name: name)
        case let .turnSwitch(name, on): .turnSwitch(name: name, on: on)
        case let .scroll(down): .scroll(down: down)
        case let .typeText(field, text):
            slots.slotID(for: text, field: field).map { .typeSlot(slotID: $0, field: field) }
        }
    }

    private mutating func coalesceIfPossible(_ event: SkillDemonstrationEvent) -> Bool {
        guard let last = items.last, last.appBundleID == event.appBundleID else { return false }
        switch (last.kind, event.kind) {
        case (.openApp, .openApp):
            return true
        case let (.scroll(prevDown), .scroll(nextDown))
            where prevDown == nextDown && last.timestamp.duration(to: event.timestamp) <= Self.scrollCoalesceWindow:
            items[items.count - 1].timestamp = event.timestamp
            return true
        case let (.typeText(prevField, prevText), .typeText(nextField, nextText))
            where prevField == nextField && last.typingSessionID == event.typingSessionID:
            let combined = event.isIncremental ? prevText + nextText : nextText
            items[items.count - 1].kind = .typeText(field: nextField, text: combined)
            items[items.count - 1].timestamp = event.timestamp
            return true
        default:
            return false
        }
    }

    public static func isRecordable(_ kind: SkillDemonstrationEvent.Kind) -> Bool {
        switch kind {
        case .openApp, .scroll:
            return true
        case let .press(name), let .turnSwitch(name, _):
            guard (try? Skill.single(name)) != nil else { return false }
            return !AskFinder.staysWithPerson(name)
        case let .typeText(field, _):
            guard let field else { return true }
            guard (try? Skill.single(field)) != nil else { return false }
            return !AskFinder.staysWithPerson(field)
        }
    }

    private static func sanitizedDisplayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(/[";“”„«»\n\r]+/, with: " ")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Recorded Workflow" : String(trimmed.prefix(48))
    }

    private static func uniqueSlotName(for field: String?, existing: Set<String>) -> String {
        let rawBase = (field ?? "text")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isASCII && $0.isLetter }
        let base = rawBase.isEmpty ? "text" : String(rawBase.prefix(12))
        if !existing.contains(base) { return base }
        for suffix in ["two", "three", "four", "extra", "value", "note"] {
            let candidate = String((base + suffix).prefix(16))
            if !existing.contains(candidate) { return candidate }
        }
        return "value"
    }

    public static func defaultTriggerPhrase(name: String, slots: [SkillSlotDraft]) -> String {
        let clean = name.lowercased()
            .replacing(/[^a-z0-9 ]+/, with: " ")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "run workflow" : clean
        guard !slots.isEmpty else { return base }
        let placeholders = slots.map { "{\($0.name)}" }.joined(separator: " and ")
        return "\(base) \(placeholders)"
    }
}
