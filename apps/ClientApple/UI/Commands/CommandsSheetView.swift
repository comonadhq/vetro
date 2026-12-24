import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct CommandsSheetView: View {
    let store: WorkspaceStore
    let actions: [VetroAction]
    let closeThen: (@escaping () -> Void) -> Void

    @FocusState private var isFieldFocused: Bool

    private static let maxVetroRows = 3

    private var word: String {
        store.menus.word.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var vetroRows: [VetroAction] {
        guard !word.isEmpty, store.menus.searchID == nil || notice != nil else {
            return []
        }
        return Array(actions.filter { $0.isEnabled && $0.matches(word) }.prefix(Self.maxVetroRows))
    }

    var body: some View {
        KitSheet(title: "Commands", verbatimSubtitle: appName, onClose: store.closeMenuSearch) {
            VStack(spacing: 0) {
                KitScrollPage {
                    if let notice {
                        noticeCard(notice)
                        if word.isEmpty {
                            keptCard
                        }
                    } else if word.isEmpty {
                        startCards
                    } else {
                        matchCards
                    }
                    if !vetroRows.isEmpty {
                        KitCard { ForEach(vetroRows) { vetroRow($0) } }
                    }
                }
                KitSearchField(
                    prompt: "Search Commands",
                    identifier: "commands.searchField",
                    text: Binding(get: { store.menus.word }, set: store.setMenuSearchWord)
                )
                .focused($isFieldFocused)
                .submitLabel(.search)
            }
        }
        .onAppear { isFieldFocused = true }
        .onChange(of: store.canUseMenuCommands) { store.searchMenus() }
    }

    private var appName: String? {
        if case let .found(matches) = store.menus.outcome { matches.app.name } else { nil }
    }

    @ViewBuilder
    private var startCards: some View {
        messageCard("Type a word, such as Save. A tap runs the command on the Mac.")
        keptCard
    }

    @ViewBuilder
    private var keptCard: some View {
        if !store.keptCommandsOfFrontApp.isEmpty {
            KitCard {
                ForEach(store.keptCommandsOfFrontApp, id: \.self) { command in
                    commandRow(MenuCommandMatch(
                        command: command,
                        isAvailable: store.canUseMenuCommands,
                        shortcut: nil
                    ))
                }
            }
        }
    }

    @ViewBuilder
    private var matchCards: some View {
        if case let .found(matches) = store.menus.outcome {
            if matches.rows.isEmpty {
                messageCard("No menu command matches.")
            } else {
                KitCard { ForEach(matches.rows) { commandRow($0) } }
            }
            if matches.hasMore, !matches.rows.isEmpty {
                Text("More commands match. Type one more word.")
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary.color)
                    .frame(maxWidth: .infinity)
            }
        } else if store.menus.searchID != nil {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 96)
        } else {
            messageCard("No menu command matches.")
        }
    }

    private func commandRow(_ match: MenuCommandMatch) -> some View {
        let isKept = store.menus.kept.contains(match.command)
        return HStack(spacing: 0) {
            Button {
                Task { await store.runMenuCommand(match.command) }
            } label: {
                KitRow(verbatimTitle: match.command.title, verbatimSubtitle: subtitle(of: match)) {
                    if let shortcut = match.shortcut {
                        Text(verbatim: shortcut.legend)
                            .font(.callout.monospaced())
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!match.isAvailable)
            .opacity(match.isAvailable ? 1 : 0.5)
            .accessibilityLabel(Text(verbatim: spokenName(of: match)))
            .accessibilityIdentifier("commands.row")
            Button {
                store.setKept(!isKept, match.command)
            } label: {
                Image(systemName: isKept ? "pin.fill" : "pin")
                    .font(.body.weight(.medium))
                    .foregroundStyle(isKept ? KitTint.blue.color : palette.textSecondary.color)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .accessibilityLabel(isKept ? "Remove Key" : "Keep as Key")
            .accessibilityValue(Text(verbatim: match.command.title))
            .accessibilityIdentifier("commands.keep")
        }
    }

    private func subtitle(of match: MenuCommandMatch) -> String {
        let path = match.command.menuPath
        return match.isAvailable ? path : "\(path) · \(String(localized: "Not available now"))"
    }

    private func spokenName(of match: MenuCommandMatch) -> String {
        [match.command.title, subtitle(of: match), match.shortcut?.spokenName].compactMap(\.self)
            .joined(separator: ", ")
    }

    private func vetroRow(_ action: VetroAction) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: action.systemImage, tint: .blue),
            title: action.title,
            verbatimSubtitle: "Vetro",
            action: { closeThen { Task { await action.run() } } },
            trailing: {
                if action.isOn {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(KitTint.blue.color)
                        .accessibilityHidden(true)
                }
            }
        )
        .accessibilityAddTraits(action.isOn ? [.isSelected] : [])
        .accessibilityIdentifier("commands.action.\(action.id)")
    }

    private func messageCard(_ message: LocalizedStringResource) -> some View {
        KitCard {
            Text(message)
                .font(.body)
                .foregroundStyle(palette.textSecondary.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 24)
        }
    }

    private func noticeCard(_ notice: CommandsNotice) -> some View {
        KitCard {
            VStack(spacing: 6) {
                Text(notice.title)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                if let nextStep = notice.nextStep {
                    Text(nextStep)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                if notice.canTryAgain {
                    Button("Try Again") { store.searchMenus() }
                        .font(.headline)
                        .foregroundStyle(palette.textAction.color)
                        .frame(minHeight: 44)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 20)
        }
        .accessibilityIdentifier("commands.notice")
    }

    private var notice: CommandsNotice? {
        if let reason = store.menuBlockReason {
            return CommandsNotice(title: reason.title, nextStep: reason.nextStep)
        }
        if !store.isMenuSearchKnownToMac {
            return CommandsNotice(title: "Update Vetro on the Mac to search its menus.")
        }
        if store.menus.hasNoAnswer {
            return CommandsNotice(title: "The Mac gave no answer.", canTryAgain: true)
        }
        return store.menus.outcome.flatMap(CommandsNotice.init)
    }
}

struct CommandsNotice {
    let title: LocalizedStringResource
    var nextStep: LocalizedStringResource?
    var canTryAgain = false

    init(title: LocalizedStringResource, nextStep: LocalizedStringResource? = nil, canTryAgain: Bool = false) {
        self.title = title
        self.nextStep = nextStep
        self.canTryAgain = canTryAgain
    }

    init?(_ outcome: MenuSearchOutcome) {
        switch outcome {
        case .found:
            return nil
        case let .inputBlocked(reason):
            self.init(title: reason.title, nextStep: reason.nextStep, canTryAgain: true)
        case .noMenus:
            self.init(title: "The app in front has no menus.")
        case let .accessNeeded(app):
            self.init(title: "Allow Accessibility for \(app.name) in System Settings on the Mac.")
        case let .notResponding(app):
            self.init(title: "\(app.name) does not respond.", canTryAgain: true)
        }
    }
}
