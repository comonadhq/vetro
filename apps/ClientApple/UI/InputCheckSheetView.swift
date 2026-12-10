import SwiftUI

struct InputCheckSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters

        KitSheet(title: "Input Check", onClose: { dismiss() }, content: {
            KitScrollPage {
                KitSection(header: "Physical Keyboard Forwarding") {
                    KitValueRow(title: "State", value: forwarder.isForwardingPaused ? "Paused" : "Active")
                    KitValueRow(title: "Held Keys", verbatimValue: "\(forwarder.heldScancodes.count)")
                    KitValueRow(title: "Keys Pressed", verbatimValue: "\(counters.keysPressedCount)")
                    KitValueRow(title: "Keys Released", verbatimValue: "\(counters.keysReleasedCount)")
                    KitValueRow(title: "Synthetic Blur Releases", verbatimValue: "\(counters.syntheticReleasesCount)")
                }
                KitSection(header: "Pointer, Scroll, and Shortcuts") {
                    KitValueRow(title: "Pointer Events", verbatimValue: "\(counters.pointerEventsCount)")
                    KitValueRow(title: "Scroll Events", verbatimValue: "\(counters.scrollEventsCount)")
                    KitValueRow(title: "System Actions", verbatimValue: "\(counters.systemActionsCount)")
                    KitValueRow(title: "Last Event", value: counters.lastEventSummary)
                }
                KitSection(header: "Video Decoder") {
                    KitValueRow(title: "Rendered Frames", verbatimValue: "\(store.videoRenderer.renderedFrameCount)")
                    KitValueRow(
                        title: "Keyframe Requests",
                        verbatimValue: "\(store.videoRenderer.keyframeRequestCount)"
                    )
                    KitValueRow(
                        title: "Dropped Awaiting IDR",
                        verbatimValue: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                    )
                }
            }
        })
    }
}
