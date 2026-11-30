import CoreGraphics

/// Image-space geometry, independent of preview scale and mouse-event delivery.
enum CropSelectionGeometry {
    enum Handle: Int, CaseIterable {
        case nw, n, ne, e, se, s, sw, w
        var x: CGFloat { [0, 0.5, 1, 1, 1, 0.5, 0, 0][rawValue] }
        var y: CGFloat { [0, 0, 0, 0.5, 1, 1, 1, 0.5][rawValue] }
    }

    static func selection(from anchor: CGPoint, to point: CGPoint, bounds: CGSize,
                          aspectRatio: CGFloat?) -> CGRect {
        let start = CGPoint(x: min(bounds.width, max(0, anchor.x)), y: min(bounds.height, max(0, anchor.y)))
        let dx = point.x - start.x, dy = point.y - start.y
        let maxWidth = dx < 0 ? start.x : bounds.width - start.x
        let maxHeight = dy < 0 ? start.y : bounds.height - start.y
        var width = min(abs(dx), maxWidth), height = min(abs(dy), maxHeight)
        if let ratio = validRatio(aspectRatio) {
            width = max(abs(dx), abs(dy) * ratio)
            width = min(width, maxWidth, maxHeight * ratio)
            height = width / ratio
        }
        return CGRect(x: dx < 0 ? start.x - width : start.x,
                      y: dy < 0 ? start.y - height : start.y, width: width, height: height)
    }

    static func resize(_ rect: CGRect, handle: Handle, to point: CGPoint, bounds: CGSize,
                       aspectRatio: CGFloat?) -> CGRect {
        guard let ratio = validRatio(aspectRatio) else {
            var left = rect.minX, right = rect.maxX, top = rect.minY, bottom = rect.maxY
            if handle.x == 0 { left = max(0, min(right - 1, point.x)) }
            if handle.x == 1 { right = min(bounds.width, max(left + 1, point.x)) }
            if handle.y == 0 { top = max(0, min(bottom - 1, point.y)) }
            if handle.y == 1 { bottom = min(bounds.height, max(top + 1, point.y)) }
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        if handle.x != 0.5, handle.y != 0.5 {
            let anchor = CGPoint(x: handle.x == 0 ? rect.maxX : rect.minX,
                                 y: handle.y == 0 ? rect.maxY : rect.minY)
            let target = CGPoint(x: handle.x == 0 ? min(anchor.x - 1, point.x) : max(anchor.x + 1, point.x),
                                 y: handle.y == 0 ? min(anchor.y - 1, point.y) : max(anchor.y + 1, point.y))
            return selection(from: anchor, to: target, bounds: bounds, aspectRatio: ratio)
        }
        // Side handles keep the opposite side and the perpendicular center fixed.
        if handle.x != 0.5 {
            let anchor = handle.x == 0 ? rect.maxX : rect.minX
            let available = handle.x == 0 ? anchor : bounds.width - anchor
            let maxHeight = 2 * min(rect.midY, bounds.height - rect.midY)
            let width = min(max(max(1, ratio), handle.x == 0 ? anchor - point.x : point.x - anchor), available, maxHeight * ratio)
            return CGRect(x: handle.x == 0 ? anchor - width : anchor,
                          y: rect.midY - width / ratio / 2, width: width, height: width / ratio)
        }
        let anchor = handle.y == 0 ? rect.maxY : rect.minY
        let available = handle.y == 0 ? anchor : bounds.height - anchor
        let maxWidth = 2 * min(rect.midX, bounds.width - rect.midX)
        let height = min(max(max(1, 1 / ratio), handle.y == 0 ? anchor - point.y : point.y - anchor), available, maxWidth / ratio)
        return CGRect(x: rect.midX - height * ratio / 2,
                      y: handle.y == 0 ? anchor - height : anchor, width: height * ratio, height: height)
    }

    enum Hit: Equatable { case handle(Handle), move }

    /// What a press at `point` grabs. Each edge has a band that reaches `grab` outside the
    /// frame along its full length, and corners take a longer part of each edge. Inside, the
    /// bands leave the middle half free, so a small frame can still be moved.
    static func hit(_ rect: CGRect, at point: CGPoint, grab: CGFloat) -> Hit? {
        guard rect.insetBy(dx: -grab, dy: -grab).contains(point) else { return nil }
        let inX = min(grab, rect.width / 4), inY = min(grab, rect.height / 4)
        let cornerX = min(grab * 1.6, rect.width / 3), cornerY = min(grab * 1.6, rect.height / 3)
        let edgeX: CGFloat? = point.x <= rect.minX + inX ? 0 : point.x >= rect.maxX - inX ? 1 : nil
        let edgeY: CGFloat? = point.y <= rect.minY + inY ? 0 : point.y >= rect.maxY - inY ? 1 : nil
        if edgeX == nil, edgeY == nil { return .move }
        let x = edgeX ?? (point.x <= rect.minX + cornerX ? 0 : point.x >= rect.maxX - cornerX ? 1 : 0.5)
        let y = edgeY ?? (point.y <= rect.minY + cornerY ? 0 : point.y >= rect.maxY - cornerY ? 1 : 0.5)
        return Handle.allCases.first { $0.x == x && $0.y == y }.map(Hit.handle) ?? .move
    }

    /// Where a handle sits on the frame.
    static func point(of handle: Handle, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * handle.x, y: rect.minY + rect.height * handle.y)
    }

    static func move(_ rect: CGRect, from start: CGPoint, to point: CGPoint, bounds: CGSize) -> CGRect {
        CGRect(x: max(0, min(bounds.width - rect.width, rect.minX + point.x - start.x)),
               y: max(0, min(bounds.height - rect.height, rect.minY + point.y - start.y)),
               width: rect.width, height: rect.height)
    }

    private static func validRatio(_ ratio: CGFloat?) -> CGFloat? {
        guard let ratio, ratio.isFinite, ratio > 0 else { return nil }
        return ratio
    }
}
