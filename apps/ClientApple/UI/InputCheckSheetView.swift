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
                    KitValueRow(title: "Held Keys", value: "\(forwarder.heldScancodes.count)")
                    KitValueRow(title: "Keys Pressed", value: "\(counters.keysPressedCount)")
                    KitValueRow(title: "Keys Released", value: "\(counters.keysReleasedCount)")
                    KitValueRow(title: "Synthetic Blur Releases", value: "\(counters.syntheticReleasesCount)")
                }
                KitSection(header: "Pointer, Scroll, and Shortcuts") {
                    KitValueRow(title: "Pointer Events", value: "\(counters.pointerEventsCount)")
                    KitValueRow(title: "Scroll Events", value: "\(counters.scrollEventsCount)")
                    KitValueRow(title: "System Actions", value: "\(counters.systemActionsCount)")
                    KitValueRow(title: "Last Event", value: counters.lastEventSummary)
                }
                KitSection(header: "Video Decoder") {
                    KitValueRow(title: "Rendered Frames", value: "\(store.videoRenderer.renderedFrameCount)")
                    KitValueRow(title: "Keyframe Requests", value: "\(store.videoRenderer.keyframeRequestCount)")
                    KitValueRow(
                        title: "Dropped Awaiting IDR",
                        value: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                    )
                }
            }
        })
    }
}
