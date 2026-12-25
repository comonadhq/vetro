import SwiftUI

struct TouchRestView: View {
    private static let smallestGap: CGFloat = 30

    let shown: CGRect?

    @State private var resting: CGRect?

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
        .onChange(of: shown) { earlier, now in
            if let place = Self.uncovered(from: earlier, to: now) {
                resting = place
            }
        }
        .task(id: resting) {
            guard resting != nil, await (try? Task.sleep(for: TapRest.time)) != nil else {
                return
            }
            resting = nil
        }
    }

    static func uncovered(from earlier: CGRect?, to now: CGRect?) -> CGRect? {
        guard let earlier else {
            return nil
        }
        guard let now, now.intersects(earlier) else {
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
