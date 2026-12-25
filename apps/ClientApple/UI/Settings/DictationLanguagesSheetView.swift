import SwiftUI

private let palette = KitPalette.standard

struct DictationLanguagesSheetView: View {
    let store: WorkspaceStore
    let onClose: () -> Void

    @State private var order: (suggested: [String], more: [String])?

    private var catalog: DictationCatalog? {
        store.productivity.dictationCatalog
    }

    private var chosen: DictationLanguages {
        catalog?.chosen(from: store.dictationLanguages) ?? store.dictationLanguages
    }

    private var isFull: Bool {
        chosen.names.count == DictationLanguages.most
    }

    var body: some View {
        KitSheet(title: "Dictation Languages", onClose: onClose) {
            KitScrollPage {
                if let order, !(order.suggested + order.more).isEmpty {
                    Text(
                        isFull
                            ? "Two languages are chosen. Tap one to turn it off."
                            : "Choose one or two. A key beside the microphone changes between them."
                    )
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    KitSection(header: "Suggested", footer: "Your speech stays on this device.") {
                        ForEach(order.suggested, id: \.self, content: row)
                    }
                    if !order.more.isEmpty {
                        KitSection(header: "More Languages") {
                            ForEach(order.more, id: \.self, content: row)
                        }
                    }
                } else if order != nil {
                    Text("Dictation does not work on this device.")
                        .font(.body)
                        .foregroundStyle(palette.textSecondary.color)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        }
        .modifier(DictationDownloadQuestion(store: store, isOwner: true))
        .task {
            await store.loadDictationCatalog()
            if order == nil, let catalog {
                order = (catalog.suggested(for: store.dictationLanguages), catalog.more(for: store.dictationLanguages))
            }
        }
        .onAppear { store.productivity.isDictationSheetOpen = true }
        .onDisappear {
            store.productivity.isDictationSheetOpen = false
            store.dismissDictationDownload()
        }
    }

    private func row(_ name: String) -> some View {
        let isChosen = chosen.names.contains(name)
        let isOut = !isChosen && percent(of: name) == nil && !store.hasPlaceForDictationLanguage
        return HStack(spacing: 12) {
            Button {
                store.chooseDictationLanguage(name)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: DictationLanguages.title(of: name))
                            .font(.body)
                            .foregroundStyle(palette.textPrimary.color)
                        if let detail = detail(of: name) {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(palette.textSecondary.color)
                        }
                    }
                    Spacer(minLength: 0)
                    trailing(name, isChosen: isChosen)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isOut)
            .accessibilityAddTraits(isChosen ? [.isSelected] : [])
            if percent(of: name) != nil {
                Button(action: store.stopDictationDownload) {
                    Image(systemName: "stop.circle")
                        .font(.title3)
                        .foregroundStyle(palette.textAction.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop")
            }
        }
        .padding(.horizontal, 16)
        .opacity(isOut ? 0.45 : 1)
    }

    @ViewBuilder
    private func trailing(_ name: String, isChosen: Bool) -> some View {
        if isChosen {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .accessibilityHidden(true)
        } else if catalog?.installed.contains(name) == false, percent(of: name) == nil {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
        }
    }

    private func percent(of name: String) -> Int? {
        guard case let .running(running, percent) = store.productivity.dictationDownload, running == name else {
            return nil
        }
        return percent
    }

    private func detail(of name: String) -> LocalizedStringResource? {
        if let percent = percent(of: name) {
            return "Downloading… \(percent)%"
        }
        if store.productivity.dictationDownload == .failed(name) {
            return "Did not download. Check the network and tap again."
        }
        return catalog?.installed.contains(name) == false ? "Needs a download" : nil
    }
}

struct DictationDownloadQuestion: ViewModifier {
    let store: WorkspaceStore
    let isOwner: Bool

    private var name: String? {
        guard case let .asking(name) = store.productivity.dictationDownload,
              store.productivity.isDictationSheetOpen == isOwner,
              !store.faceIDLockController.shouldBlockVideoFrames
        else {
            return nil
        }
        return name
    }

    func body(content: Content) -> some View {
        content.alert(
            Text("Download \(name.map { DictationLanguages.title(of: $0) } ?? "")?"),
            isPresented: Binding(get: { name != nil }, set: { if !$0 { store.dismissDictationDownload() } }),
            presenting: name
        ) { name in
            Button("Download") { store.downloadDictationLanguage(name) }
            Button("Not Now", role: .cancel) {}
        } message: { _ in
            Text("Dictation needs speech files from Apple. Your speech stays on this device.")
        }
    }
}
