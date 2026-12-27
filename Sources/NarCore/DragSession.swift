/// Tells a new drag from the contents that an older drag left on the drag pasteboard.
public struct DragPasteboardSession: Sendable {
    private var baseline: Int?
    public init() {}
    /// The mouse went down. The count from the last release stays the one to compare with: Finder can publish
    /// the drag of a selected file before Nar hears of the click, and the count of that moment would hide the drag.
    public mutating func began(changeCount: Int) { if baseline == nil { baseline = changeCount } }
    public mutating func ended(changeCount: Int) { baseline = changeCount }
    public func isFresh(changeCount: Int) -> Bool { baseline != nil && changeCount != baseline }
}

/// Decides when a drag opens the wheel. ⌘ or a scroll opens it. A wheel that closed, or that the pointer left,
/// opens again at the pointer with the next ⌘ press or scroll of the same drag.
public struct WheelRequest: Sendable {
    public private(set) var shown = false
    private var requested = false
    private var keyWasHeld = false
    public init() {}
    public mutating func scrolled() { requested = true }
    /// `pointerOnWheel` is true while the wheel is open and the pointer is over it.
    public mutating func opens(keyHeld: Bool, pointerOnWheel: Bool) -> Bool {
        if keyHeld, !keyWasHeld { requested = true }
        keyWasHeld = keyHeld
        guard requested else { return false }
        requested = false
        guard !shown || !pointerOnWheel else { return false }
        shown = true
        return true
    }
}
