import AppKit

struct WheelGeometry {
    /// A wheel with one ring, or one of the two layers of the file wheel.
    enum Layer: Equatable {
        case single
        case groups
        /// The second layer: a fan around the angle of its group.
        case fan(angle: CGFloat, step: CGFloat, clockwise: Bool)
    }
    /// The width of the frame around the tiles.
    static let frame: CGFloat = 5
    static let layeredSize: CGFloat = 376
    /// A ring with up to four tiles is the first layer of the file wheel. More tiles need a wider ring.
    static func singleRadius(_ count: Int) -> CGFloat { count > 4 ? 148 : 122 }
    static func singleSize(_ count: Int) -> CGFloat { 2 * (singleRadius(count) + 8) }
    let bounds: NSRect
    let count: Int
    var layer = Layer.single
    /// From 0 to 1. The layers move inward as the second opens: the middle needs no room for the file any more.
    var shrink: CGFloat = 0
    /// From 0 to 1: how far the second layer has grown.
    var spread: CGFloat = 1
    /// How deep the tiles of both layers are.
    private var depth: CGFloat { 66 }
    /// How far the first layer moves inward.
    static let shift: CGFloat = 24
    var scale: CGFloat { min(bounds.width, bounds.height) / (layer == .single ? Self.singleSize(count) : Self.layeredSize) }
    var center: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }
    var radius: CGFloat {
        switch layer { case .single: return Self.singleRadius(count) * scale; case .groups: return (122 - Self.shift * shrink) * scale; case .fan: return inner + max(30, depth * spread) * scale }
    }
    var inner: CGFloat {
        // The middle has room for the dragged file, so it does not cover the petals.
        switch layer { case .single: return 56 * scale; case .groups: return (56 - Self.shift * shrink) * scale; case .fan: return (138 - Self.shift * shrink) * scale }
    }
    /// The angle of one petal.
    var delta: CGFloat {
        if case .fan(_, let step, _) = layer { return step }
        return 360 / CGFloat(max(1, count))
    }
    var startAngle: CGFloat {
        if case .fan(let angle, let step, let clockwise) = layer { return angle + (clockwise ? 1 : -1) * step * CGFloat(count - 1) / 2 }
        return count == 3 ? 180 : 90
    }
    /// The middle angle of a petal.
    func angle(_ index: Int) -> CGFloat {
        if case .fan(_, _, false) = layer { return startAngle + CGFloat(index) * delta }
        return startAngle - CGFloat(index) * delta
    }
    /// The outline of a wheel with one ring.
    var ringOutline: NSBezierPath { circle(radius + Self.frame * scale) }
    /// The hole in the middle, inside a frame as wide as the outer one.
    var hole: NSBezierPath { circle(inner - Self.frame * scale) }
    private func circle(_ r: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r))
    }
    /// The outline of the file wheel: the first layer, and the open fan as one shape with it.
    /// `ring` is the first layer; `spread` tells how far the fan is out of it, from 0 to 1.
    static func outline(ring: WheelGeometry, fan: WheelGeometry?, spread: CGFloat) -> NSBezierPath {
        let scale = ring.scale, center = ring.center, small = ring.radius + frame * scale
        guard let fan, fan.count > 0, spread > 0, case .fan(let middle, _, _) = fan.layer else { return ring.ringOutline }
        let large = small + (fan.radius + frame * scale - small) * spread
        let half = fan.delta * CGFloat(fan.count) / 2
        guard half < 174 else { return ring.circle(large) }
        func point(_ r: CGFloat, _ degrees: CGFloat) -> NSPoint { NSPoint(x: center.x + r*cos(degrees * .pi/180), y: center.y + r*sin(degrees * .pi/180)) }
        func degrees(_ length: CGFloat, _ r: CGFloat) -> CGFloat { asin(min(0.9, length/r)) * 180 / .pi }
        // The sides stay parallel to the sides of the tiles, so the frame has one width everywhere.
        let side = frame * scale - fan.gap / 2
        func a(_ r: CGFloat) -> CGFloat { middle - half - degrees(side, r) }
        func b(_ r: CGFloat) -> CGFloat { middle + half + degrees(side, r) }
        let corner = min(21 * scale, (large-small) / 2), fillet = min(9 * scale, (large-small) / 3)
        let turn = degrees(corner, large), bend = degrees(fillet, small)
        let path = NSBezierPath()
        func round(to end: NSPoint, corner: NSPoint) {
            let from = path.currentPoint
            func toward(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x+(corner.x-p.x)*0.6, y: p.y+(corner.y-p.y)*0.6) }
            path.curve(to: end, controlPoint1: toward(from), controlPoint2: toward(end))
        }
        path.move(to: point(large-corner, a(large-corner)))
        round(to: point(large, a(large)+turn), corner: point(large, a(large)))
        path.appendArc(withCenter: center, radius: large, startAngle: a(large)+turn, endAngle: b(large)-turn, clockwise: false)
        round(to: point(large-corner, b(large-corner)), corner: point(large, b(large)))
        path.line(to: point(small+fillet, b(small+fillet)))
        let end = a(small) + 360 - bend, start = b(small) + bend
        if start < end {
            round(to: point(small, start), corner: point(small, b(small)))
            path.appendArc(withCenter: center, radius: small, startAngle: start, endAngle: end, clockwise: false)
            round(to: point(small+fillet, a(small+fillet)), corner: point(small, a(small)))
        } else { path.line(to: point(small+fillet, a(small+fillet))) }
        path.close()
        return path
    }
    func labelCenters(_ index: Int) -> [NSPoint] {
        let angle = angle(index) * .pi / 180
        // The area center moves inward as petals get wider. A fixed radius
        // centers eight-item menus but pushes five-item PDF labels outward.
        // Use the centroid of the annular sector, including its angular gap.
        let sweep = min(delta, 358.2) * .pi / 180
        let centroid = count > 1
            ? 4 * sin(sweep/2) * (pow(radius,3)-pow(inner,3)) / (3*sweep*(radius*radius-inner*inner))
            : (radius+inner)/2
        let preferred = centroid/radius
        var nearby: [CGFloat] = [preferred]
        for step in 1...12 {
            let distance = CGFloat(step) * CGFloat(0.02)
            nearby.append(preferred + distance)
            nearby.append(preferred - distance)
        }
        var fractions: [CGFloat] = nearby.filter { $0 > inner/radius && $0 < 0.95 }
        fractions.append(contentsOf: [0.73,0.75,0.71,0.77,0.69,0.79,0.67,0.81])
        var result: [NSPoint] = []
        let cosine = cos(angle), sine = sin(angle)
        let offsets: [CGFloat] = [0, -4, 4, -8, 8]
        for fraction in fractions {
            let radial = radius * fraction
            for offset in offsets {
                let tangent = offset * scale
                result.append(NSPoint(x: center.x + radial*cosine - tangent*sine,
                                      y: center.y + radial*sine + tangent*cosine))
            }
        }
        return result
    }
    /// The free room between two petals. It has the same width from the inner to the outer edge.
    var gap: CGFloat { 7 * scale }
    /// The petal for a point. The room between petals counts too, so a drop there is never lost.
    func index(at point: NSPoint) -> Int? {
        guard count > 0 else { return nil }
        let distance = hypot(point.x - center.x, point.y - center.y), edge = 8 * scale
        guard distance >= inner - edge, distance <= radius + edge else { return nil }
        let degrees = atan2(point.y - center.y, point.x - center.x) * 180 / .pi
        return (0..<count).first { abs((degrees - angle($0)).remainder(dividingBy: 360)) <= delta / 2 }
    }
    func petal(_ index: Int) -> NSBezierPath {
        // The sides are parallel to the middle of the gap, so the gap is even.
        let mid = angle(index), half = delta/2, single = count == 1 && delta >= 360
        func side(_ r: CGFloat) -> CGFloat { single ? 0.9 : asin(min(0.9, gap/2/r)) * 180 / .pi }
        let room = 2 * inner * sin(max(1, min(90, half - side(inner))) * .pi / 180)
        let outerCorner = 13 * scale, innerCorner = min(9 * scale, room / 4)
        func point(_ r: CGFloat, _ degrees: CGFloat) -> NSPoint {
            NSPoint(x: center.x+r*cos(degrees * .pi/180), y: center.y+r*sin(degrees * .pi/180))
        }
        let outerTurn = outerCorner/radius*180 / .pi, innerTurn = innerCorner/inner*180 / .pi
        let a = mid-half+side(radius), b = mid+half-side(radius), c = mid-half+side(inner), d = mid+half-side(inner)
        let up = radius-outerCorner, low = inner+innerCorner
        func round(_ path: NSBezierPath, to end: NSPoint, corner: NSPoint) {
            let from = path.currentPoint
            func toward(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x+(corner.x-p.x)*0.6, y: p.y+(corner.y-p.y)*0.6) }
            path.curve(to: end, controlPoint1: toward(from), controlPoint2: toward(end))
        }
        let path = NSBezierPath()
        path.move(to: point(up, mid-half+side(up)))
        round(path, to: point(radius, a+outerTurn), corner: point(radius, a))
        path.appendArc(withCenter: center, radius: radius, startAngle: a+outerTurn, endAngle: b-outerTurn, clockwise: false)
        round(path, to: point(up, mid+half-side(up)), corner: point(radius, b))
        path.line(to: point(low, mid+half-side(low)))
        round(path, to: point(inner, d-innerTurn), corner: point(inner, d))
        path.appendArc(withCenter: center, radius: inner, startAngle: d-innerTurn, endAngle: c+innerTurn, clockwise: true)
        round(path, to: point(low, mid-half+side(low)), corner: point(inner, c))
        path.close()
        return path
    }
}
