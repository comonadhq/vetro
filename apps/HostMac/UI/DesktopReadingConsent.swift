import SwiftUI

private let palette = KitPalette.standard

struct DesktopReadingConsent: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let request: DesktopAsk.Request
    @Binding var work: Task<Void, Never>?
    @State private var selected: DesktopReadingChoice?

    private var assistant: AskAssistant { mac.ask.services.assistant }

    var body: some View {
        let choices = desktop.readingChoices(on: mac)
        let summary = DesktopExplanation.recognizes(request.words)
        let suggestText = summary && !request.scanFailed && choices.contains(.explain(.text))
        let suggested: DesktopReadingChoice = suggestText ? .explain(.text) : .labels
        let choice = selected ?? suggested
        let provider = assistant.provider
        VStack(alignment: .leading, spacing: 12) {
            DesktopStepCard(
                symbol: request.visualSearch ? "scope" : "text.viewfinder",
                title: title,
                detail: "The result stays on this Mac until you dismiss it or change windows."
            )
            if let line = mac.askScreenLine {
                AskScreenNotice(mac: mac, line: line)
            } else if request.scanFailed {
                Label(
                    "Vetro couldn’t scan this window. Try Read Visible Text.",
                    systemImage: "exclamationmark.triangle"
                )
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) { sources(choices, choice: choice) }
                VStack(alignment: .leading, spacing: 12) { sources(choices, choice: choice) }
            }
            Divider()
            if choices.contains(choice) {
                confirmation(choice, provider: provider)
            } else {
                Text("This option is no longer available. Choose what Vetro can read again.")
                    .foregroundStyle(palette.textCaution.color)
            }
            if summary, !choices.contains(.explain(.text)), !choices.contains(.explain(.vision)) {
                Text("For a summary, choose a local model in Settings, Ask, Advanced.")
                    .foregroundStyle(palette.textSecondary.color)
            }
            if !assistant.vision.available, !mac.ask.services.link.isPending, choices.contains(.scan),
               request.visualSearch || DesktopVision.subject(request.words) != nil {
                DesktopVisionRow(mac: mac)
            }
        }
    }

    @ViewBuilder
    private func confirmation(_ choice: DesktopReadingChoice, provider: AskProvider) -> some View {
        Text(verbatim: choice.detail(model: provider.title)).fixedSize(horizontal: false, vertical: true)
        if choice == .labels || choice == .scan, let model = desktop.rowSuggestionProvider(on: mac) {
            Text("If there’s no exact match, \(model.title) can suggest a row from the text on this Mac.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        if choice.needsPicture {
            Text(
                "One picture may include private information. Vetro skips windows with detected fields or dialogs "
                    + "and discards the picture after use."
            )
            .font(.callout).foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
        Button {
            work = Task {
                guard !Task.isCancelled, selected == nil || selected == choice else { return }
                await desktop.confirmReading(choice, for: request, provider: provider, on: mac)
            }
        } label: {
            Text(verbatim: choice == .scan ? choice.title : choice.title + " Once")
        }
        .buttonStyle(.kit(.consent))
        .accessibilityIdentifier(choice.identifier)
    }

    private var title: String {
        if request.visualSearch { return "Look for “\(request.words)”" }
        return request.words.isEmpty ? "Read this window once?" : request.words
    }

    @ViewBuilder
    private func sources(_ choices: [DesktopReadingChoice], choice: DesktopReadingChoice) -> some View {
        source("Visible text", icon: "text.alignleft", options: choices.filter { !$0.needsPicture }, choice: choice)
        source("Window image", icon: "photo", options: choices.filter(\.needsPicture), choice: choice)
    }

    private func source(
        _ label: String, icon: String, options: [DesktopReadingChoice], choice: DesktopReadingChoice
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: icon).font(.headline).padding(.leading, 8).padding(.bottom, 3)
            if options.isEmpty {
                Text("Allow Vetro for Mac in \(HostFunction.screenRecording.title) to scan an image.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color).padding(.leading, 8)
            }
            ForEach(options, id: \.self) { option in
                let active = choice == option
                Button { selected = option } label: {
                    HStack(spacing: 8) {
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(active ? KitTint.blue.color : palette.textSecondary.color)
                            .accessibilityHidden(true)
                        Text(verbatim: option.title).fontWeight(active ? .semibold : .regular)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .background(KitTint.blue.color.opacity(active ? 0.11 : 0), in: .rect(cornerRadius: KitRadius.inner))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier(option.identifier + ".choice")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
