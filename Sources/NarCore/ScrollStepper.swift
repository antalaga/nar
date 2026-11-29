import Foundation

/// Turns scroll events into single steps, for changing the wheel menu while dragging.
/// A mouse wheel gives one step per notch. A trackpad gives one step per `pointsPerStep`
/// points of finger travel. Momentum after the fingers lift is ignored, so one swipe
/// does not run through every menu.
public struct ScrollStepper: Sendable {
    public var pointsPerStep: Double
    /// Fast wheels send several events per notch; steps closer than this count once.
    public var minimumInterval: Double
    private var accumulated = 0.0
    private var lastStep = -Double.infinity

    public init(pointsPerStep: Double = 40, minimumInterval: Double = 0.15) {
        self.pointsPerStep = pointsPerStep
        self.minimumInterval = minimumInterval
    }

    public mutating func reset() { accumulated = 0; lastStep = -.infinity }

    /// Returns 1 for the next menu, -1 for the previous one, or 0 for no change.
    /// `deltaY` is the event's scrollingDeltaY: negative when the user scrolls down
    /// the page, whatever their natural-scrolling setting is. Scrolling down goes forward.
    public mutating func step(deltaY: Double, precise: Bool, momentum: Bool, time: Double) -> Int {
        guard !momentum, deltaY.isFinite, deltaY != 0 else { return 0 }
        let direction = deltaY < 0 ? 1 : -1
        if precise {
            // A change of direction starts a new count.
            if accumulated != 0, (accumulated < 0) != (deltaY < 0) { accumulated = 0 }
            accumulated += deltaY
            guard abs(accumulated) >= pointsPerStep else { return 0 }
            accumulated = 0
        }
        guard time - lastStep >= minimumInterval else { return 0 }
        lastStep = time
        return direction
    }
}
