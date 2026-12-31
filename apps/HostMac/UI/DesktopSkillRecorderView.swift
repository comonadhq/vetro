import Commander
import SwiftUI

private let palette = KitPalette.standard

struct DesktopSkillRecorderView: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    private var recorder: DesktopSkillRecorder { desktop.talk.recorder }

    var body: some View {
        switch recorder.state {
        case .idle:
            EmptyView()
        case let .recording(steps, skippedSensitive, lastStep):
            recordingBanner(steps: steps, skippedSensitive: skippedSensitive, lastStep: lastStep)
        case let .reviewing(draft):
            reviewCard(draft)
        }
    }

    private func recordingBanner(steps: Int, skippedSensitive: Int, lastStep: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(palette.textAction.color).frame(width: 9, height: 9)
                Text("Watch and Learn").font(.headline)
                Spacer()
                Text("\(steps) of \(SkillRecorderSession.maxSteps) steps")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.textSecondary.color)
            }
            Text("Demonstrate the steps with your mouse or keyboard, then say “done, call it …” or press ⌃⌥W.")
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
            if let lastStep {
                Label("Last step: \(lastStep)", systemImage: "checkmark.circle")
                    .font(.caption.weight(.medium))
            }
            if skippedSensitive > 0 {
                Label(
                    "Skipped \(skippedSensitive) sensitive, protected, or guarded action(s).",
                    systemImage: "hand.raised.shield"
                )
                .font(.caption)
                .foregroundStyle(palette.textCaution.color)
            }
            HStack {
                Button("Done & Review") {
                    Task { _ = await recorder.finishForReview(named: "", on: mac) }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(!recorder.canFinishRecording)
                .accessibilityIdentifier("desktopRecorder.finish")
                Button("Cancel") { recorder.cancel() }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopRecorder.cancel")
            }
        }
        .padding(12)
        .background(.primary.opacity(0.04), in: .rect(cornerRadius: KitRadius.outer))
    }

    private func reviewCard(_ draft: SkillDraft) -> some View {
        let preview = recorder.previewCompilation(skills: mac.ask.services.skills)
        let apps = recorder.draftApps(for: draft)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Review Recorded Skill", systemImage: "wand.and.stars").font(.headline)
                Spacer()
                Text("No code or saved text")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary.color)
            }
            reviewFields(draft)
            reviewSteps(draft)
            if case let .success(compiled) = preview {
                reviewPermissions(compiled.skill)
            }
            if !apps.isEmpty {
                reviewApps(apps)
            }
            if draft.skippedSensitiveCount > 0 {
                Label(
                    "Skipped \(draft.skippedSensitiveCount) sensitive or guarded action(s) while recording.",
                    systemImage: "hand.raised.shield"
                )
                .font(.caption)
                .foregroundStyle(palette.textCaution.color)
            }
            if draft.skippedSlotLimitCount > 0 {
                let limit = SkillRecorderSession.maxSlots
                Label(
                    "Skipped \(draft.skippedSlotLimitCount) typed step(s) past the \(limit)-placeholder limit.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(palette.textCaution.color)
            }
            if let message = errorMessage(preview: preview) {
                Text(message).font(.caption).foregroundStyle(palette.textDestructive.color)
            }
            Text("Saved skills stay on this Mac, are digest-verified, and follow your approval rules.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary.color)
            HStack {
                Button("Discard") { recorder.cancel() }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopRecorder.discard")
                Spacer()
                Button("Save Skill") {
                    _ = recorder.saveReviewed(hand: DesktopHand(), on: mac)
                }
                .buttonStyle(.kit(.consent))
                .disabled(!isSuccess(preview))
                .accessibilityIdentifier("desktopRecorder.save")
            }
        }
        .padding(12)
        .background(.primary.opacity(0.04), in: .rect(cornerRadius: KitRadius.outer))
    }

    private func reviewFields(_ draft: SkillDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(
                "Skill name",
                text: Binding(
                    get: { draft.name },
                    set: { value in recorder.updateDraft { $0.name = value } }
                )
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("desktopRecorder.name")
            TextField(
                "Voice phrase",
                text: Binding(
                    get: { draft.triggerPhrase },
                    set: { value in recorder.updateTriggerPhrase(value) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("desktopRecorder.phrase")
            if !draft.slots.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spoken placeholders").font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                    ForEach(draft.slots) { slot in
                        HStack {
                            Text("{\(slot.name)}").font(.caption.monospaced())
                            if let field = slot.fieldName {
                                Text("for \(field)").font(.caption).foregroundStyle(palette.textSecondary.color)
                            }
                            Spacer()
                            TextField(
                                "Slot name",
                                text: Binding(
                                    get: { slot.name },
                                    set: { value in recorder.renameSlot(id: slot.id, to: value) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                        }
                    }
                }
            }
        }
    }

    private func reviewSteps(_ draft: SkillDraft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Steps (\(draft.steps.count))").font(.caption.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
            ForEach(Array(draft.steps.enumerated()), id: \.element.id) { index, step in
                HStack(spacing: 8) {
                    Text("\(index + 1).").font(.caption.monospacedDigit()).foregroundStyle(palette.textSecondary.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: step.summary).font(.callout)
                        Text(verbatim: step.appName).font(.caption2).foregroundStyle(palette.textSecondary.color)
                    }
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        recorder.removeStep(id: step.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.textSecondary.color)
                }
            }
        }
    }

    private func reviewPermissions(_ skill: Skill) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Declared permissions").font(.caption.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
            ForEach(Capability.allCases.filter(skill.capabilities.contains), id: \.self) { item in
                Label(item.title, systemImage: item.symbol).font(.caption)
            }
        }
    }

    private func reviewApps(_ apps: [Skill.App]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Only in").font(.caption.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
            ForEach(apps, id: \.bundleID) { DesktopSkillApp(name: SkillAppName($0)) }
        }
    }

    private func errorMessage(preview: Result<CompiledSkill, DesktopSkillRecorder.ReviewError>) -> String? {
        if let saveError = recorder.saveError { return saveError }
        if case let .failure(error) = preview { return error.message }
        return nil
    }

    private func isSuccess(_ preview: Result<CompiledSkill, DesktopSkillRecorder.ReviewError>) -> Bool {
        if case .success = preview { return true }
        return false
    }
}
