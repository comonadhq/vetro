import CoreGraphics

enum WindowMatch {
    static func find(
        _ sighting: WindowSighting,
        above others: [WindowSighting],
        port: any WindowPort
    ) throws(WindowFailure) -> WindowState {
        let windows = try port.windows(of: sighting.processID).filter { !$0.isSheet }
        let near = windows.filter { $0.frame.isNear(sighting.frame) }
        guard near.count > 1 else {
            guard let only = near.first else {
                throw windows.isEmpty ? .gone : .refused
            }
            return only
        }
        let named = near.filter { $0.title == sighting.title }
        if named.count == 1, let only = named.first {
            return only
        }
        let candidates = named.isEmpty ? near : named
        guard let point = freePoint(of: sighting.frame, below: others),
              let element = try port.window(at: point, of: sighting.processID),
              let hit = candidates.first(where: { $0.element == element })
        else {
            throw .refused
        }
        return hit
    }

    static func freePoint(of frame: CGRect, below others: [WindowSighting]) -> CGPoint? {
        let edges = others.map(\.frame).filter { $0.intersects(frame) }
        let columns = steps(from: frame.minX, to: frame.maxX, edges: edges.flatMap { [$0.minX, $0.maxX] })
        let rows = steps(from: frame.minY, to: frame.maxY, edges: edges.flatMap { [$0.minY, $0.maxY] })
        for row in rows {
            for column in columns {
                let point = CGPoint(x: column, y: row)
                if !edges.contains(where: { $0.contains(point) }) {
                    return point
                }
            }
        }
        return nil
    }

    private static func steps(from start: CGFloat, to end: CGFloat, edges: [CGFloat]) -> [CGFloat] {
        let marks = ([start, end] + edges.filter { $0 > start && $0 < end }).sorted()
        return zip(marks, marks.dropFirst()).filter { $1 - $0 >= 1 }.map { ($0 + $1) / 2 }
    }
}
