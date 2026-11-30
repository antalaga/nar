import AppKit
import NarCore

/// What the drag wheel offers, and the order of its menus when you scroll.
enum WheelMenus {
    /// Edit Photo has these as sections, so the wheel does not list them again for one photo.
    static let photoSections:Set<ToolKind>=[.annotateImage,.frameImage,.cropImage,.redactImage]
    /// Edit Video has these as sections, so the wheel does not list them again for one video.
    static let videoSections:Set<ToolKind>=[.trimVideo,.cropVideo,.changeVideoSpeed,.redactVideo,.muteVideo]
    /// Edit Audio has these as sections, so the wheel does not list them again for one sound file.
    static let audioSections:Set<ToolKind>=[.trimAudio,.normalizeAudio,.audioChannels,.redactAudio]
    static func tools(for urls:[URL])->[ToolKind] {
        var tools=FeatureCatalog.tools(for:urls)
        if tools.contains(.editImage) { tools=tools.filter { !photoSections.contains($0) } }
        if tools.contains(.editVideo) { tools=tools.filter { !videoSections.contains($0) } }
        if tools.contains(.editAudio) { tools=tools.filter { !audioSections.contains($0) } }
        return tools
    }
    static let orderKey="wheelScrollOrder"
    /// The menus in scroll order. The first scroll step opens the first one.
    static var order:[WheelMode] {
        get {
            let stored=(UserDefaults.standard.string(forKey:orderKey) ?? "").split(separator:",").compactMap { WheelMode(rawValue:String($0)) }
            return Set(stored) == Set(WheelMode.allCases) && stored.count == WheelMode.allCases.count ? stored:WheelMode.allCases
        }
        set { UserDefaults.standard.set(newValue.map(\.rawValue).joined(separator:","),forKey:orderKey) }
    }
    static func title(_ mode:WheelMode)->String {
        switch mode { case .convert:return "Conversion";case .tools:return "File tools";case .actions:return "File actions" }
    }
}

/// The wheel's colors, from the app's accent.
enum WheelColor {
    static var highlight:(start:NSColor,end:NSColor) { (NarAccent.color,NarAccent.tone(0.13,1.0)) }
    static var ink:NSColor { NarAccent.tone(0.86,0.50) }
    static var tint:(start:NSColor,end:NSColor) { (NarAccent.tone(0.04,1.0),NarAccent.tone(0.12,0.99)) }
}
