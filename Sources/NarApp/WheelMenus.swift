import Foundation
import NarCore

/// What the drag wheel offers, and the order of its menus when you scroll.
enum WheelMenus {
    /// Edit Photo has these as sections, so the wheel does not list them again for one photo.
    static let photoSections:Set<ToolKind>=[.annotateImage,.frameImage,.cropImage,.redactImage]
    static func tools(for urls:[URL])->[ToolKind] {
        let tools=FeatureCatalog.tools(for:urls)
        return tools.contains(.editImage) ? tools.filter { !photoSections.contains($0) }:tools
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
