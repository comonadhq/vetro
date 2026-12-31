import SwiftUI

struct WayPlan: Equatable, Sendable {
    static let size = CGSize(width: 320, height: 96)
    static let signRadius: CGFloat = 14
    static let gap: CGFloat = 14

    let house: CGRect
    let mac: CGRect
    let phone: CGRect
    let sign: CGPoint
    let rods: [CGFloat]

    init(_ way: MacWay) {
        let middle: CGFloat = 57
        switch way {
        case .wifi:
            house = CGRect(x: 42, y: 4, width: 236, height: 88)
            mac = CGRect(x: 66, y: 36, width: 64, height: 42)
            phone = CGRect(x: 228, y: 31, width: 28, height: 52)
            rods = [middle]
        case .tailscale, .cloudflare:
            house = CGRect(x: 10, y: 4, width: 116, height: 88)
            mac = CGRect(x: 36, y: 36, width: 64, height: 42)
            phone = CGRect(x: 282, y: 31, width: 28, height: 52)
            rods = way == .cloudflare ? [middle - 4, middle + 4] : [middle]
        }
        let wall = max(mac.maxX, way == .wifi ? mac.maxX : house.maxX)
        sign = CGPoint(x: (wall + phone.minX) / 2, y: middle)
    }

    var rodStart: CGFloat { mac.maxX + 8 }
    var rodEnd: CGFloat { phone.minX - 6 }

    func pieces(_ state: WayState) -> [ClosedRange<CGFloat>] {
        guard state == .broken else {
            return [rodStart ... rodEnd]
        }
        let gapMiddle = (sign.x + Self.signRadius + rodEnd) / 2
        return [rodStart ... gapMiddle - Self.gap / 2, gapMiddle + Self.gap / 2 ... rodEnd]
    }
}

struct WayHouse: Shape {
    func path(in rect: CGRect) -> Path {
        let corner = rect.height * 0.1
        let eaves = rect.minY + rect.height * 0.3
        let top = CGPoint(x: rect.midX, y: rect.minY)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX, y: eaves),
            radius: corner
        )
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: eaves), tangent2End: top, radius: corner)
        path.addArc(tangent1End: top, tangent2End: CGPoint(x: rect.maxX, y: eaves), radius: corner)
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: eaves),
            tangent2End: CGPoint(x: rect.maxX, y: rect.maxY),
            radius: corner
        )
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.midX, y: rect.maxY),
            radius: corner
        )
        path.closeSubpath()
        return path
    }
}
