import SwiftUI

enum VetroPrism: Equatable, Sendable {
    case light
    case plain

    struct Stop: Equatable, Sendable {
        let hex: UInt32
        let place: Double
    }

    static let stops = [
        Stop(hex: 0x2F6FE4, place: 0),
        Stop(hex: 0xBFE4FF, place: 0.52),
        Stop(hex: 0xFFA95E, place: 1)
    ]

    init(in optics: VetroOpticalPolicy) {
        self = optics.glass ? .light : .plain
    }

    var gradient: Gradient {
        switch self {
        case .light:
            Gradient(stops: Self.stops.map { .init(color: KitRGB(hex: $0.hex).color, location: $0.place) })
        case .plain:
            Gradient(colors: [KitPalette.standard.divider.color])
        }
    }
}

struct VetroPrismEdge<Outline: InsettableShape>: View {
    let outline: Outline
    @Environment(\.vetroOptics) private var optics

    var body: some View {
        outline
            .strokeBorder(
                LinearGradient(gradient: VetroPrism(in: optics).gradient, startPoint: .leading, endPoint: .trailing),
                lineWidth: 1
            )
            .mask(alignment: .top) {
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: KitRadius.outer * 0.7)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
