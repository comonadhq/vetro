import SwiftUI

struct InputCheckSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters

        NavigationStack {
            List {
                Section("Physical Keyboard Forwarding") {
                    LabeledContent("State", value: forwarder.isForwardingPaused ? "Paused" : "Active")
                    LabeledContent("Held Keys", value: "\(forwarder.heldScancodes.count)")
                    LabeledContent("Keys Pressed", value: "\(counters.keysPressedCount)")
                    LabeledContent("Keys Released", value: "\(counters.keysReleasedCount)")
                    LabeledContent("Synthetic Blur Releases", value: "\(counters.syntheticReleasesCount)")
                }
                Section("Pointer, Scroll, and Shortcuts") {
                    LabeledContent("Pointer Events", value: "\(counters.pointerEventsCount)")
                    LabeledContent("Scroll Events", value: "\(counters.scrollEventsCount)")
                    LabeledContent("System Actions", value: "\(counters.systemActionsCount)")
                    LabeledContent("Last Event", value: counters.lastEventSummary)
                }
                Section("Video Decoder") {
                    LabeledContent("Rendered Frames", value: "\(store.videoRenderer.renderedFrameCount)")
                    LabeledContent("Keyframe Requests", value: "\(store.videoRenderer.keyframeRequestCount)")
                    LabeledContent(
                        "Dropped Awaiting IDR",
                        value: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                    )
                }
            }
            .navigationTitle("Input Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}
