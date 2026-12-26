import SwiftUI

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false
    var isCovered = false
    var isStripLow = false

    @State private var modeStart = ContinuousClock.now

    var body: some View {
        ZStack { shownMessages }
            .environment(\.modeStart, modeStart)
            .onChange(of: store.pictureTool) { modeStart = .now }
    }

    @ViewBuilder private var shownMessages: some View {
        let messages = store.messages(in: .workspace(isCovered: isCovered, showsGuide: showsGuide))
        if messages.first?.id.kind == .guide {
            stack(messages)
                .background(measureBannerFrame)
                .frame(maxHeight: .infinity, alignment: .top)
        } else if !messages.isEmpty {
            ViewThatFits(in: .vertical) {
                stack(messages)
                    .background(measureBannerFrame)
                ScrollView { stack(messages) }
                    .environment(\.isMessageScrolling, true)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicatorsFlash(onAppear: true)
                    .softLowerEdge()
                    .background(measureBannerFrame)
            }
            .frame(maxHeight: .infinity, alignment: isStripLow ? .bottom : .top)
        }
    }

    private func stack(_ messages: [OpenMessage]) -> some View {
        VStack(spacing: 0) {
            ForEach(messages) { WorkspaceMessageView(store: store, kind: $0.id.kind) }
        }
        .refusingPalms(for: store)
        .dynamicTypeSize(...(messages.count > 1 ? DynamicTypeSize.accessibility2 : .accessibility5))
        .modifier(MessageLife(
            store: store,
            place: isCovered ? .page : .workspace(isCovered: false, showsGuide: showsGuide)
        ))
    }

    private var measureBannerFrame: some View {
        GeometryReader { bannerProxy in
            Color.clear.preference(
                key: WorkspaceRegionFramesKey.self,
                value: WorkspaceMeasuredFrames(
                    statusBannerFrame: bannerProxy.frame(in: .named(WorkspaceRootView.workspaceCoordinateSpace))
                )
            )
        }
    }
}
