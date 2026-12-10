import SwiftUI

struct KeyboardTrackpadSettingsView: View {
    let store: WorkspaceStore
    @State private var showingGestureList = false
    @State private var showingToolbarEditor = false

    var body: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters

        KitScrollPage {
            KitSection(header: "Touch & Toolbar") {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "slider.horizontal.3", tint: .indigo),
                    title: "Keyboard Toolbar",
                    subtitle: "Arrange function and modifier keys and choose hold actions.",
                    action: { showingToolbarEditor = true },
                    trailing: {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(KitPalette.standard.textSecondary.color)
                            .accessibilityHidden(true)
                    }
                )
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
                KitValueRow(title: "Held Keys", verbatimValue: "\(forwarder.heldScancodes.count)")
                KitValueRow(title: "Keys Pressed", verbatimValue: "\(counters.keysPressedCount)")
                KitValueRow(title: "Keys Released", verbatimValue: "\(counters.keysReleasedCount)")
                KitValueRow(title: "Synthetic Blur Releases", verbatimValue: "\(counters.syntheticReleasesCount)")
            }

            KitSection(
                header: "Pointer, Scroll, and Shortcuts",
                footer: """
                Direct touch taps, drags, and two-finger scrolls act on the Mac picture. \
                Trackpad pinch zooms Mac content while picture pinch zooms locally.
                """
            ) {
                KitValueRow(title: "Pointer Events", verbatimValue: "\(counters.pointerEventsCount)")
                KitValueRow(title: "Scroll Events", verbatimValue: "\(counters.scrollEventsCount)")
                KitValueRow(title: "System Actions", verbatimValue: "\(counters.systemActionsCount)")
                KitValueRow(title: "Last Event", value: counters.lastEventSummary)
            }
        }
        .sheet(isPresented: $showingGestureList) {
            GestureGuideSheetView(mode: .gestureList) {
                showingGestureList = false
            }
        }
        .sheet(isPresented: $showingToolbarEditor) {
            ToolbarEditorSheetView(store: store) {
                showingToolbarEditor = false
            }
        }
    }
}
