import SwiftUI

struct NoticeTimes: Equatable, Sendable {
    var short = Duration.seconds(6)
    var long = Duration.seconds(20)

    func time(isVoiceOverOn: Bool, isScrolling: Bool) -> Duration {
        isVoiceOverOn || isScrolling ? long : short
    }
}

extension EnvironmentValues {
    @Entry var noticeTimes = NoticeTimes()
}

struct MessageLife: ViewModifier {
    let store: WorkspaceStore
    let place: MessagePlace

    @Environment(\.noticeTimes) private var times
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.isMessageScrolling) private var isScrolling

    private struct Life: Equatable {
        let ids: [MessageID]
        let time: Duration
    }

    func body(content: Content) -> some View {
        let life = Life(
            ids: store.messagesThatEnd(in: place),
            time: times.time(isVoiceOverOn: isVoiceOverOn, isScrolling: isScrolling)
        )
        content.task(id: life) {
            if !life.ids.isEmpty, await (try? Task.sleep(for: life.time)) != nil {
                store.endMessages(life.ids)
            }
        }
    }
}
