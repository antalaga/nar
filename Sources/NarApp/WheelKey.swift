import AppKit

/// The one key that opens a wheel during a drag: ⌘, alone. A scroll does the same.
enum WheelKey {
    static func isHeld(_ flags:NSEvent.ModifierFlags)->Bool {
        flags.intersection([.control,.option,.shift,.command]) == .command
    }
}
