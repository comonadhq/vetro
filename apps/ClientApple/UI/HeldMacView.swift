import SwiftUI

private let palette = KitPalette.standard

struct HeldMacLayer: View {
    let store: WorkspaceStore
    let isCovered: Bool

    var body: some View {
        let page = store.sessionPage
        ZStack {
            if let place = store.heldPlace, page == .held || page == .arriving {
                HeldMacView(store: store, place: place, isCovered: isCovered, showsCard: page == .held)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .kitAnimation(.quick, value: store.heldPlace == nil)
    }
}

struct HeldMacView: View {
    let store: WorkspaceStore
    let place: HeldPlace
    let isCovered: Bool
    let showsCard: Bool

    @State private var isLong = false

    var body: some View {
        ZStack {
            PrivacyFrostView(frost: place.frost)
            if showsCard {
                card.messagesAtTheBottom(of: store, isCovered: isCovered)
            }
        }
        .task(id: place.startedAt) {
            isLong = false
            guard await (try? Task.sleep(until: place.startedAt + HeldPlace.patience, clock: .continuous)) != nil
            else {
                return
            }
            isLong = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(showsCard ? .isModal : [])
        .accessibilityHidden(!showsCard)
        .accessibilityIdentifier("workspace.held")
    }

    private var card: some View {
        let words = place.words(for: store.failoverStatus, isLong: isLong)
        return FrostPlate {
            VStack(spacing: 10) {
                if !store.failoverStatus.isWaitingForNetwork {
                    ProgressView()
                        .tint(palette.textAction.color)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 10) {
                    Text(words.title)
                        .kitType(.question)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(words.line)
                        .kitType(.detail)
                        .foregroundStyle(palette.textSecondary.color)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Button("Show My Macs", action: store.releasePlace)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.textAction.color)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                    .accessibilityIdentifier("workspace.showMacs")
            }
        }
        .kitSpeaking([words.title, words.line])
    }
}

struct FrostPlate<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                KitPlate {
                    content
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(24)
                }
                .shadow(color: .black.opacity(0.14), radius: 24, y: 10)
                .frame(maxWidth: 340)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
