import AppKit
import Commander
import SwiftUI
import UniformTypeIdentifiers

private let palette = KitPalette.standard

struct DesktopSkillRows: View {
    struct Candidate: Identifiable {
        let skill: Skill
        let data: Data
        var id: String { skill.id }
    }

    let mac: HostSessionController
    let skills: DesktopSkills
    @State var candidate: Candidate?

    var body: some View {
        KitSectionHeader(title: "Built In")
        KitCard { ForEach(SkillBook.builtIn) { row($0).kitRowInset() } }
        KitFooter(
            text: "A skill turns a phrase into steps for one app. \(mac.ask.services.preferences.approval.promise)"
        )
        KitSectionHeader(title: "Added by You")
        KitCard {
            ForEach(skills.added) { added in
                VStack(alignment: .leading, spacing: 10) {
                    row(added.skill)
                    Button("Remove “\(added.skill.name)”", role: .destructive) { skills.remove(added.id) }
                        .buttonStyle(.kit(.destructive))
                }
                .kitRowInset()
            }
            ForEach(skills.changed, id: \.self) { id in
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.shield", tint: .caution),
                    title: "“\(id)” changed after you added it",
                    subtitle: "Vetro does not use it."
                ) {
                    Button("Remove") { skills.remove(id) }.buttonStyle(.kit())
                }
            }
            HStack {
                Button("Add Skill…", action: choose)
                Button("Record a Skill (⌃⌥W)") {
                    mac.ask.services.desktop.toggleWatchAndLearn(on: mac, hand: DesktopHand())
                }
                .disabled(!mac.ask.isOn || mac.activeSessionID != nil)
            }
            .buttonStyle(.kit())
            .kitRowInset()
            if let failure = skills.failure { KitErrorText(text: failure).kitRowInset() }
        }
        KitFooter(text: "A skill file holds phrases and named steps. It holds no code, no keys and no text to type.")
            .sheet(item: $candidate) { item in
                DesktopSkillReview(skill: item.skill) {
                    mac.interruptAsk(.stopped)
                    skills.add(item.skill, from: item.data)
                    candidate = nil
                } cancel: {
                    candidate = nil
                }
            }
    }

    private func row(_ skill: Skill) -> some View {
        DisclosureGroup {
            DesktopSkillDetails(skill: skill)
        } label: {
            HStack(spacing: 10) {
                DesktopSkillIcon(skill: skill)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: skill.name)
                    Text(verbatim: skill.summary).kitType(.detail).foregroundStyle(palette.textSecondary.color)
                }
                Spacer()
                Toggle(skill.name, isOn: Binding(
                    get: { skills.isOn(skill) },
                    set: { on in
                        mac.interruptAsk(.stopped)
                        skills.turn(skill, on: on)
                    }
                ))
                .labelsHidden().toggleStyle(.switch)
            }
        }
        .accessibilityIdentifier("ask.skill.\(skill.id)")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Vetro skill file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do throws(SkillProblem) {
            let file = try DesktopSkills.read(url)
            skills.failure = nil
            candidate = Candidate(skill: file.skill, data: file.data)
        } catch {
            skills.failure = error.message
        }
    }
}

struct DesktopSkillIcon: View {
    let skill: Skill

    var body: some View {
        if let id = skill.apps.first?.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26)
        } else {
            Image(systemName: skill.sites.isEmpty ? "puzzlepiece.extension" : "globe")
                .foregroundStyle(palette.textAction.color).frame(width: 26, height: 26)
        }
    }
}

struct DesktopSkillDetails: View {
    let skill: Skill

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("It can ask to").font(.callout.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
                ForEach(Capability.allCases.filter(skill.capabilities.contains), id: \.self) { item in
                    Label(item.title, systemImage: item.symbol).font(.callout)
                }
            }
            if !skill.apps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Only in").font(.callout.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
                    ForEach(skill.apps, id: \.bundleID) { DesktopSkillApp(name: SkillAppName($0)) }
                }
            }
            if !skill.sites.isEmpty {
                Text(verbatim: "Sites that get your words: " + skill.sites.joined(separator: ", ")).font(.callout)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Say").font(.callout.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
                ForEach(skill.tasks) { task in
                    Text(verbatim: "“\(task.example)”").font(.callout)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

struct DesktopSkillApp: View {
    let name: SkillAppName

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name.real ?? "\(name.declared) · not on this Mac").font(.callout.weight(.medium))
            Text(verbatim: name.bundleID).font(.body.monospaced())
            if name.isWrong {
                Label(
                    "The file calls this app “\(name.declared)”. Vetro refuses it.",
                    systemImage: "exclamationmark.shield"
                )
                .font(.callout).foregroundStyle(KitPalette.standard.textCaution.color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct DesktopSkillReview: View {
    let skill: Skill
    let add: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                DesktopSkillIcon(skill: skill)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add the “\(skill.name)” Skill?").font(.headline)
                    Text(verbatim: skill.summary).font(.callout).foregroundStyle(palette.textSecondary.color)
                }
            }
            ScrollView { DesktopSkillDetails(skill: skill) }
                .frame(maxHeight: 300).scrollBounceBehavior(.basedOnSize)
            Text("Its steps follow your approval setting. If the file changes later, Vetro stops using it.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.kit()).keyboardShortcut(.cancelAction)
                Button("Add Skill", action: add).buttonStyle(.kit(.consent))
                    .disabled(skill.apps.contains { SkillAppName($0).isWrong })
            }
        }
        .kitWindow(width: 440)
    }
}

extension Capability {
    var symbol: String {
        switch effect {
        case .looks: "eye"
        case .arranges: "macwindow.on.rectangle"
        case .acts: "hand.tap"
        case .writes: "character.cursor.ibeam"
        case .shares: "globe"
        }
    }
}
