import SwiftUI

struct TouchRestView<Content: Equatable>: View {
    let content: Content
    let frame: CGRect?

    @Environment(\.touchRestTime) private var restTime
    @State private var resting: CGRect?
    @State private var turns = 0

    private struct Shown: Equatable {
        let content: Content
        let frame: CGRect?
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let resting {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {}
                    .frame(width: resting.width, height: resting.height)
                    .offset(x: resting.minX, y: resting.minY)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: Shown(content: content, frame: frame)) { earlier, now in
            let isNew = earlier.content != now.content || resting != nil
            if let place = TouchRest.place(from: earlier.frame, to: now.frame, isNew: isNew) {
                resting = resting?.union(place) ?? place
                turns += 1
            }
        }
        .task(id: turns) {
            guard resting != nil, await (try? Task.sleep(for: restTime)) != nil else {
                return
            }
            resting = nil
        }
    }
}

extension EnvironmentValues {
    @Entry var touchRestTime = TapRest.time
}

enum TouchRest {
    private static let smallestGap: CGFloat = 30

    static func place(from earlier: CGRect?, to now: CGRect?, isNew: Bool) -> CGRect? {
        guard let earlier, let now else {
            return earlier ?? now
        }
        return isNew ? earlier.union(now) : uncovered(from: earlier, to: now)
    }

    private static func uncovered(from earlier: CGRect, to now: CGRect) -> CGRect? {
        guard now.intersects(earlier) else {
            return earlier
        }
        if earlier.maxY - now.maxY >= smallestGap {
            return CGRect(x: earlier.minX, y: now.maxY, width: earlier.width, height: earlier.maxY - now.maxY)
        }
        if now.minY - earlier.minY >= smallestGap {
            return CGRect(x: earlier.minX, y: earlier.minY, width: earlier.width, height: now.minY - earlier.minY)
        }
        return nil
    }
}
