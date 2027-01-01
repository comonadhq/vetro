import SwiftUI

extension EnvironmentValues {
    @Entry var modeStart: ContinuousClock.Instant?
}

struct ModeClock: ViewModifier {
    let tool: PictureTool?

    @State private var start = ContinuousClock.now

    func body(content: Content) -> some View {
        content
            .environment(\.modeStart, start)
            .onChange(of: tool) { start = .now }
    }
}

struct ModeBadge: View {
    private static let openTime = Duration.seconds(4)

    private struct Opening: Equatable {
        let isOpen: Bool
        let start: ContinuousClock.Instant?
    }

    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    var tint = KitTint.blue
    let stopLabel: LocalizedStringResource
    let onStop: () -> Void

    @State private var choice: Bool?
    @Environment(\.modeStart) private var start
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOpen: Bool {
        choice ?? start.map { $0.duration(to: .now) < Self.openTime } ?? true
    }

    var body: some View {
        KitTap(action: isOpen ? onStop : open) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                if isOpen {
                    Text(title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, isOpen ? 16 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.capsule)
        }
        .foregroundStyle(.white)
        .glassEffect(.regular.tint(tint.solid).interactive(), in: .capsule)
        .pillHighlight()
        .accessibilityRepresentation {
            Button(action: onStop) { Text(stopLabel) }
                .accessibilityIdentifier("workspace.mode.\(id)")
        }
        .padding(.top, 6)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .task(id: Opening(isOpen: isOpen, start: start)) {
            guard isOpen, let start else {
                return
            }
            let rest = choice == nil ? Self.openTime - start.duration(to: .now) : Self.openTime
            if await (try? Task.sleep(for: rest)) != nil {
                withAnimation(KitMotion.quick.animation(reduceMotion: reduceMotion)) { choice = false }
            }
        }
    }

    private func open() {
        withAnimation(KitMotion.quick.animation(reduceMotion: reduceMotion)) { choice = true }
    }
}

struct PencilOffer: View {
    static let question: LocalizedStringResource = "Draw with pressure and tilt?"

    let store: WorkspaceStore

    var body: some View {
        KitBanner {
            KitBannerSymbol(systemImage: "applepencil.tip")
        } message: {
            Text(Self.question)
        } actions: {
            KitBannerButton(
                title: "Draw",
                tint: KitPalette.standard.textAction.color,
                action: store.acceptPencilOffer
            )
        }
    }
}

extension ModeBadge {
    init(function: VetroFunction, stopLabel: LocalizedStringResource, onStop: @escaping () -> Void) {
        self.init(
            id: function.id,
            title: function.title,
            systemImage: function.glyph.systemImage,
            stopLabel: stopLabel,
            onStop: onStop
        )
    }
}
