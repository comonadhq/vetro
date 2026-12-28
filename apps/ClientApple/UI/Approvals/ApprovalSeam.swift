import CoreProtocol
import SwiftUI

extension EnvironmentValues {
    @Entry var hasRoomForApprovalSeam = false
}

extension ApprovalCard {
    enum Seam {
        case reading, ready, pending, complete, denied, faded

        var isCopper: Bool { self == .complete }
        var hollow: Bool { self == .reading || self == .ready || self == .pending }
        var grains: Int { self == .faded ? 0 : ApprovalRequest.nonceByteCount }
    }

    func seam(after finish: ClientApprovals.Finish?) -> Seam {
        switch phase {
        case .asking: isRead ? .ready : .reading
        case .queued(.denied), .waitingForMac(.denied), .ended(.denied): .denied
        case .checkingPerson, .queued(.approved), .waitingForMac(.approved): .pending
        case .ended(.done) where finish?.id == id && finish?.sent == .approved: .complete
        case .ended(.done) where finish?.id == id && finish?.sent == .denied: .denied
        case .ended, .unknownResult: .faded
        }
    }
}

struct ApprovalSeam: View {
    let state: ApprovalCard.Seam
    let ended: Date?
    @Environment(\.vetroOptics) private var optics

    nonisolated static let minimumHeight: CGFloat = 500

    init(card: ApprovalCard, finish: ClientApprovals.Finish?) {
        state = card.seam(after: finish)
        ended = finish?.id == card.id ? finish?.at : nil
    }

    var body: some View {
        Group {
            if let ended, optics.motion == .full, state.isCopper || state == .faded {
                let duration = state.isCopper ? 0.66 : 0.24
                let frames = (0 ... 40).map { ended.addingTimeInterval(duration * Double($0) / 40) }
                TimelineView(.explicit(frames)) { frame in
                    grains(progress: min(1, max(0, frame.date.timeIntervalSince(ended) / duration)))
                }
            } else {
                grains(progress: 1)
            }
        }
        .frame(maxWidth: 184)
        .frame(height: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func grains(progress: Double) -> some View {
        let count = progress < 1 ? ApprovalRequest.nonceByteCount : state.grains
        let copper = state.isCopper
        let hollow = state.hollow || state == .faded
        return Canvas { context, size in
            guard count > 0 else { return }
            let pitch = size.width / CGFloat(count + 3)
            let radius = min(1.55, pitch * 0.34)
            let ink = copper ? KitTone.copper.color : KitPalette.standard.textSecondary.color
            for index in 0 ..< count {
                let place = Double(index) / Double(count - 1)
                let sweep = copper ? min(1, max(0, (progress - 0.55 * (1 - place)) / 0.38)) : 0
                let glint = sin(.pi * sweep)
                let x = (CGFloat(index) + 2 - 1.35 * sweep) * pitch
                let dot = Path(ellipseIn: CGRect(
                    x: x - radius, y: size.height / 2 - radius, width: 2 * radius, height: 2 * radius
                ))
                if hollow {
                    context.stroke(dot, with: .color(ink), lineWidth: 0.8)
                } else {
                    context.fill(dot, with: .color(ink))
                    if glint > 0 {
                        context.fill(dot, with: .color(.white.opacity(0.88 * glint)))
                    }
                }
            }
        }
        .opacity(state == .faded ? 1 - progress : state == .reading ? 0.64 : 1)
    }
}
