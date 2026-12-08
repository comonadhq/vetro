import SwiftUI

struct KeyboardTrackpadSettingsView: View {
    let store: WorkspaceStore
    @State private var showingGestureList = false

    var body: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters

        KitScrollPage {
            KitSection(header: "Touch Gestures") {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "hand.draw", tint: .blue),
                    title: "Gesture List",
                    subtitle: "Scroll, three- and four-finger swipes, and pinch.",
                    action: { showingGestureList = true },
                    trailing: {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(KitPalette.standard.textSecondary.color)
                            .accessibilityHidden(true)
                    }
                )
            }

            KitSection(header: "Physical Keyboard Forwarding") {
                KitValueRow(title: "State", value: forwarder.isForwardingPaused ? "Paused" : "Active")
                KitValueRow(title: "Held Keys", value: "\(forwarder.heldScancodes.count)")
                KitValueRow(title: "Keys Pressed", value: "\(counters.keysPressedCount)")
                KitValueRow(title: "Keys Released", value: "\(counters.keysReleasedCount)")
                KitValueRow(title: "Synthetic Blur Releases", value: "\(counters.syntheticReleasesCount)")
            }

            KitSection(
                header: "Pointer, Scroll, and Shortcuts",
                footer: "Direct touch taps, drags, and two-finger scrolls act on the Mac picture. "
                    + "Trackpad pinch zooms Mac content while picture pinch zooms locally."
            ) {
                KitValueRow(title: "Pointer Events", value: "\(counters.pointerEventsCount)")
                KitValueRow(title: "Scroll Events", value: "\(counters.scrollEventsCount)")
                KitValueRow(title: "System Actions", value: "\(counters.systemActionsCount)")
                KitValueRow(title: "Last Event", value: counters.lastEventSummary)
            }
        }
        .sheet(isPresented: $showingGestureList) {
            GestureGuideSheetView(mode: .gestureList) {
                showingGestureList = false
            }
        }
    }
}
