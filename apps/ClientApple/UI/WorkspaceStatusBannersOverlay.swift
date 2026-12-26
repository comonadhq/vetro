import SwiftUI

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false
    var isCovered = false
    var isStripLow = false

    var body: some View {
        let messages = store.messages(in: .workspace(isCovered: isCovered, showsGuide: showsGuide))
        let guideCard = store.visibleGuideCard
        if messages.first?.id.kind == .guide {
            stack(messages, guideCard: guideCard)
                .background(measureBannerFrame)
                .frame(maxHeight: .infinity, alignment: .top)
        } else if !messages.isEmpty {
            ViewThatFits(in: .vertical) {
                stack(messages, guideCard: guideCard)
                    .background(measureBannerFrame)
                ScrollView { stack(messages, guideCard: guideCard) }
                    .environment(\.isMessageScrolling, true)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicatorsFlash(onAppear: true)
                    .softLowerEdge()
                    .background(measureBannerFrame)
            }
            .frame(maxHeight: .infinity, alignment: isStripLow ? .bottom : .top)
        }
    }

    private func stack(_ messages: [OpenMessage], guideCard: GuideCard?) -> some View {
        VStack(spacing: 0) {
            ForEach(messages) { WorkspaceMessageView(store: store, kind: $0.id.kind, guideCard: guideCard) }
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
