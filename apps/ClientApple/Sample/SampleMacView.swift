import SwiftUI

struct SampleMacView: View {
    let visit: SampleVisit
    var foldObservationOverride: FoldObservation?
    var isPadOverride: Bool?
    var observesHardwareInput = false

    var body: some View {
        WorkspaceRootView(
            store: visit.store,
            foldObservationOverride: foldObservationOverride,
            isPadOverride: isPadOverride,
            observesHardwareInput: observesHardwareInput
        )
        .defaultAppStorage(visit.defaults)
        .safeAreaInset(edge: .top, spacing: 0) {
            SampleBadge { visit.store.sampleReceiver?.end() }
        }
        .transformPreference(WorkspaceRegionFramesKey.self) { $0 = WorkspaceMeasuredFrames() }
    }
}

struct SampleBadge: View {
    let onEnd: () -> Void

    var body: some View {
        ModeBadge(
            id: "sample",
            title: "Sample Mac",
            systemImage: "desktopcomputer",
            stopLabel: "End Sample",
            onStop: onEnd
        )
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }
}
