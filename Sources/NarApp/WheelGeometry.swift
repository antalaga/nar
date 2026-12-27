import AppKit

struct WheelGeometry {
    /// A wheel with one ring, or one of the two layers of the file wheel.
    enum Layer: Equatable {
        case single
        case groups
        /// The second layer: a fan around the angle of its group.
        case fan(angle: CGFloat, step: CGFloat, clockwise: Bool)
    }
    static let layeredSize: CGFloat = 420
    /// A ring with up to four tiles is the first layer of the file wheel. More tiles need a wider ring.
    static func singleRadius(_ count: Int) -> CGFloat { count > 4 ? 124 : 94 }
    static func singleSize(_ count: Int) -> CGFloat { 2 * (singleRadius(count) + 10) }
    let bounds: NSRect
    let count: Int
    var layer = Layer.single
    var scale: CGFloat { min(bounds.width, bounds.height) / (layer == .single ? Self.singleSize(count) : Self.layeredSize) }
    var center: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }
    var radius: CGFloat {
        switch layer { case .single: return Self.singleRadius(count) * scale; case .groups: return 94 * scale; case .fan: return 196 * scale }
    }
    var inner: CGFloat {
        switch layer { case .single: return (count > 4 ? 36 : 32) * scale; case .groups: return 32 * scale; case .fan: return 110 * scale }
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
    var ringOutline: NSBezierPath {
        let r = radius + 8 * scale
        return NSBezierPath(ovalIn: NSRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r))
    }
    /// The outline of the file wheel: the first layer, and the open fan as one shape with it.
    static func outline(in bounds: NSRect, fan: WheelGeometry?) -> NSBezierPath {
        let scale = min(bounds.width, bounds.height) / layeredSize, center = NSPoint(x: bounds.midX, y: bounds.midY)
        let small = 102 * scale, large = 204 * scale
        func circle(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r)) }
        guard let fan, fan.count > 0, case .fan(let middle, _, _) = fan.layer else { return circle(small) }
        let half = fan.delta * CGFloat(fan.count) / 2 + 1
        guard half < 176 else { return circle(large) }
        func point(_ r: CGFloat, _ degrees: CGFloat) -> NSPoint { NSPoint(x: center.x + r*cos(degrees * .pi/180), y: center.y + r*sin(degrees * .pi/180)) }
        let a = middle - half, b = middle + half, corner = 20 * scale, turn = corner/large*180 / .pi
        let path = NSBezierPath()
        path.move(to: point(large-corner, a))
        path.curve(to: point(large, a+turn), controlPoint1: point(large, a), controlPoint2: point(large, a))
        path.appendArc(withCenter: center, radius: large, startAngle: a+turn, endAngle: b-turn, clockwise: false)
        path.curve(to: point(large-corner, b), controlPoint1: point(large, b), controlPoint2: point(large, b))
        path.line(to: point(small, b))
        path.appendArc(withCenter: center, radius: small, startAngle: b, endAngle: a+360, clockwise: false)
        path.close()
        return path
    }
    var disc: NSBezierPath {
        let r = inner - 4 * scale
        return NSBezierPath(ovalIn: NSRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r))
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
