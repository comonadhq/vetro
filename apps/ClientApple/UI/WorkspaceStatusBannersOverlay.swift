import SwiftUI

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false
    var isCovered = false
    var isStripLow = false
    var start: CGFloat = 0

    @Environment(\.vetroOptics) private var optics

    var body: some View {
        let messages = store.messages(in: .workspace(isCovered: isCovered, showsGuide: showsGuide))
        let values = store.messageValues
        ZStack(alignment: .top) {
            if messages.first?.id.kind == .guide {
                stack(messages, values)
                    .background(measureBannerFrame)
                    .padding(.top, start)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(arrival)
            } else if !messages.isEmpty {
                MessageStart(start: start, isLow: isStripLow) {
                    ViewThatFits(in: .vertical) {
                        stack(messages, values)
                            .background(measureBannerFrame)
                        ScrollView { stack(messages, values) }
                            .environment(\.isMessageScrolling, true)
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollIndicatorsFlash(onAppear: true)
                            .softLowerEdge()
                            .background(measureBannerFrame)
                    }
                }
                .transition(arrival)
            }
        }
        .kitAnimation(.follow, value: messages.map(\.id))
    }

    private var arrival: AnyTransition {
        optics.motion == .full ? .offset(y: -8).combined(with: .opacity) : .opacity
    }

    private func stack(_ messages: [OpenMessage], _ values: MessageValues) -> some View {
        VStack(spacing: 0) {
            ForEach(messages) { message in
                WorkspaceMessageView(store: store, kind: message.id.kind, values: values)
                    .transition(arrival)
            }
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
