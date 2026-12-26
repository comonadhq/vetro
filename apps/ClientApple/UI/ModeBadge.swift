import SwiftUI

struct ModeBadge: View {
    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    var tint = KitTint.blue
    var staysOpen = false
    let stopLabel: LocalizedStringResource
    let onStop: () -> Void

    @State private var isOpen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: isOpen ? onStop : open) {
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
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .glassEffect(.regular.tint(tint.color.mix(with: .black, by: 0.2)).interactive(), in: .capsule)
        .accessibilityRepresentation {
            Button(action: onStop) { Text(stopLabel) }
                .accessibilityIdentifier("workspace.mode.\(id)")
        }
        .padding(.top, 6)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .task(id: isOpen) {
            guard isOpen, !staysOpen, await (try? Task.sleep(for: .seconds(4))) != nil else {
                return
            }
            withAnimation(reduceMotion ? nil : .snappy) { isOpen = false }
        }
    }

    private func open() {
        withAnimation(reduceMotion ? nil : .snappy) { isOpen = true }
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
