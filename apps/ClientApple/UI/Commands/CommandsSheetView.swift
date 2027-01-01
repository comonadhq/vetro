import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct CommandsSheetView: View {
    let store: WorkspaceStore
    let facts: FunctionFacts
    let actions: [VetroAction]
    let openHome: (FunctionHit) -> Void
    let closeThen: (@escaping () -> Void) -> Void

    @FocusState private var isFieldFocused: Bool
    private enum Editor { case ask, companion }
    private static let companionWords = String(localized: "Dictate to a Mac App") + " Skydive ChatGPT"
    @State private var editor: Editor?

    private var word: String {
        store.menus.word.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var functionResults: [FunctionResult] {
        guard !word.isEmpty, store.menus.searchID == nil || notice != nil else {
            return []
        }
        let macs = store.pairedHosts.filter(store.hasSession) + store.pairedHosts.filter { !store.hasSession(with: $0) }
        return FunctionResults(query: word, macs: macs, facts: facts).inCommands
    }

    var body: some View {
        switch editor {
        case .ask:
            AskComposer(
                store: store,
                onBack: { editor = nil },
                start: { words, guidance in closeThen { store.startAsk(words, guidance: guidance) } },
                targetApp: appName,
                initialRequest: word
            )
        case .companion:
            CompanionSheet(store: store, onBack: { editor = nil })
        case nil:
            commands
        }
    }

    private var commands: some View {
        KitSheet(title: "Commands", verbatimSubtitle: appName, onClose: store.closeMenuSearch) {
            KitScrollPage {
                if word.isEmpty {
                    if let notice {
                        noticeCard(notice)
                    }
                    startCards
                } else {
                    if store.canAsk {
                        askCard
                    }
                    if isCompanionKnown, Self.companionWords.localizedCaseInsensitiveContains(word) {
                        KitCard { companionRow }
                    }
                    if let notice {
                        noticeCard(notice)
                    } else {
                        matchCards
                    }
                }
                if !functionResults.isEmpty {
                    KitCard { ForEach(functionResults) { functionRow($0) } }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                KitSearchField(
                    prompt: "Search Commands",
                    identifier: "commands.searchField",
                    text: Binding(get: { store.menus.word }, set: store.setMenuSearchWord)
                )
                .focused($isFieldFocused)
                .submitLabel(.search)
            }
        }
        .onAppear { isFieldFocused = !word.isEmpty || store.startCommandsOfFrontApp.isEmpty }
        .onChange(of: store.canUseMenuCommands) { store.searchMenus() }
    }

    private var askCard: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkle.magnifyingglass", tint: .purple),
                title: "Ask Vetro",
                verbatimSubtitle: word,
                isBeta: true,
                action: { editor = .ask },
                trailing: { KitChevron() }
            )
            .accessibilityIdentifier("commands.ask")
        }
    }

    private var appName: String? {
        guard !store.hidesWindowNames, case let .found(matches) = store.menus.outcome,
              matches.app.bundleID == store.frontmostAppBundleID else { return store.nameOfTheFrontApp }
        return matches.app.name
    }

    @ViewBuilder
    private var startCards: some View {
        let kept = store.keptCommandsOfFrontApp
        let recent = store.recentCommandsOfFrontApp
        if !kept.isEmpty {
            KitSection(header: "Pinned") { startRows(kept) }
        }
        if !recent.isEmpty {
            KitSection(header: "Recent") { startRows(recent) }
        }
        if kept.isEmpty, recent.isEmpty, notice == nil {
            messageCard("Type a word from any menu, such as Save or Export.")
        }
        if isAskKnown || isCompanionKnown {
            KitCard {
                if isAskKnown {
                    askStartRow
                }
                if isCompanionKnown {
                    companionRow
                }
            }
        }
    }

    private func startRows(_ commands: [MenuCommandName]) -> some View {
        ForEach(commands, id: \.self) { commandRow(store.keptRow($0)) }
    }

    private var isAskKnown: Bool {
        store.negotiatedProtocolFeatures?.contains(.ask) == true
    }

    private var isCompanionKnown: Bool {
        store.negotiatedProtocolFeatures?.contains(.companion) == true
    }

    @ViewBuilder private var askStartRow: some View {
        let glyph = KitRowGlyph(systemImage: "sparkle.magnifyingglass", tint: .purple)
        if let line = store.askOffLine {
            KitRow(glyph: glyph, title: "Ask Vetro", subtitle: line, isBeta: true)
                .environment(\.isKitRowDimmed, true)
                .accessibilityRepresentation {
                    Button {} label: {
                        Text(verbatim: [
                            String(localized: "Ask Vetro"), String(localized: "Beta"), String(localized: line)
                        ].joined(separator: ", "))
                    }
                    .disabled(true)
                    .accessibilityIdentifier("commands.composeAsk")
                }
        } else {
            KitRow(
                glyph: glyph,
                title: "Ask Vetro",
                subtitle: store.askAccess == .closed
                    ? store.inputBlockReason.map(store.nextStep(for:)) ?? "Control is unavailable."
                    : "Say or type what you want on this Mac.",
                isBeta: true,
                action: { editor = .ask },
                trailing: { KitChevron() }
            )
            .disabled(store.askAccess == .closed)
            .accessibilityIdentifier("commands.composeAsk")
        }
    }

    private var companionRow: some View {
        KitRow(
            glyph: store.companionGlyph,
            title: "Dictate to a Mac App",
            subtitle: "Open ChatGPT on your Mac and speak a command.",
            action: { editor = .companion },
            trailing: { KitChevron() }
        )
        .accessibilityIdentifier("commands.companion")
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
        let isKept = store.isKept(match.command)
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

    private func functionRow(_ result: FunctionResult) -> some View {
        let action = actions.first { $0.function == result.function }
        return FunctionResultRow(result: result, isOn: action?.isOn ?? false, opensPage: action == nil) { hit in
            closeThen {
                if let action {
                    Task { await action.run() }
                } else {
                    openHome(hit)
                }
            }
        }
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
        if let reason = store.blockOfTheWholeMac {
            return CommandsNotice(title: reason.title, nextStep: store.nextStep(for: reason))
        }
        if !store.isMenuSearchKnownToMac {
            return CommandsNotice(title: "Update Vetro on the Mac to search its menus.")
        }
        if store.menus.hasNoAnswer {
            return CommandsNotice(title: "The Mac gave no answer.", canTryAgain: true)
        }
        return store.menus.outcome.flatMap { CommandsNotice($0, nextStep: store.nextStep(for:)) }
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

    init?(_ outcome: MenuSearchOutcome, nextStep: (InputBlockReason) -> LocalizedStringResource) {
        switch outcome {
        case .found:
            return nil
        case let .inputBlocked(reason):
            self.init(title: reason.title, nextStep: nextStep(reason), canTryAgain: true)
        case .noMenus:
            self.init(title: "The app in front has no menus.")
        case let .accessNeeded(app):
            self.init(
                title: "Vetro cannot control \(app.name).",
                nextStep: nextStep(.accessibilityMissing),
                canTryAgain: true
            )
        case let .notResponding(app):
            self.init(title: "\(app.name) does not respond.", canTryAgain: true)
        }
    }
}
