import AppKit
import NarCore

/// What the drag wheel offers, and the order of its menus when you scroll.
enum WheelMenus {
    /// Edit Photo has these as sections, so the wheel does not list them again for one photo.
    static let photoSections:Set<ToolKind>=[.annotateImage,.frameImage,.cropImage,.redactImage]
    /// Edit Video has these as sections, so the wheel does not list them again for one video.
    static let videoSections:Set<ToolKind>=[.trimVideo,.cropVideo,.changeVideoSpeed,.redactVideo,.muteVideo]
    static func tools(for urls:[URL])->[ToolKind] {
        var tools=FeatureCatalog.tools(for:urls)
        if tools.contains(.editImage) { tools=tools.filter { !photoSections.contains($0) } }
        if tools.contains(.editVideo) { tools=tools.filter { !videoSections.contains($0) } }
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

/// The wheel's color: the highlighted choice, its text, and the petals of the Solid style.
struct WheelColor:Identifiable,Equatable {
    let id:String
    let name:String
    let highlight:(start:NSColor,end:NSColor)
    let ink:NSColor
    let tint:(start:NSColor,end:NSColor)
    static func == (a:Self,b:Self)->Bool { a.id == b.id }
    private static func rgb(_ r:Double,_ g:Double,_ b:Double)->NSColor { NSColor(srgbRed:r,green:g,blue:b,alpha:1) }
    static let all:[WheelColor]=[
        WheelColor(id:"nar",name:"Pomegranate",highlight:(rgb(0.93,0.40,0.37),rgb(1.0,0.89,0.87)),ink:rgb(0.50,0.07,0.09),tint:(rgb(1.0,0.965,0.955),rgb(0.99,0.90,0.88))),
        WheelColor(id:"ocean",name:"Ocean",highlight:(rgb(0.25,0.52,0.93),rgb(0.84,0.91,1.0)),ink:rgb(0.06,0.20,0.48),tint:(rgb(0.95,0.97,1.0),rgb(0.87,0.92,0.99))),
        WheelColor(id:"forest",name:"Forest",highlight:(rgb(0.24,0.66,0.42),rgb(0.86,0.96,0.89)),ink:rgb(0.06,0.32,0.17),tint:(rgb(0.95,0.99,0.96),rgb(0.87,0.95,0.89))),
        WheelColor(id:"violet",name:"Violet",highlight:(rgb(0.56,0.40,0.90),rgb(0.92,0.88,1.0)),ink:rgb(0.27,0.12,0.52),tint:(rgb(0.97,0.95,1.0),rgb(0.91,0.88,0.99))),
        WheelColor(id:"amber",name:"Amber",highlight:(rgb(0.96,0.62,0.18),rgb(1.0,0.93,0.82)),ink:rgb(0.50,0.27,0.02),tint:(rgb(1.0,0.98,0.94),rgb(0.99,0.93,0.84))),
        WheelColor(id:"graphite",name:"Graphite",highlight:(rgb(0.42,0.44,0.48),rgb(0.88,0.89,0.91)),ink:rgb(0.12,0.13,0.15),tint:(rgb(0.97,0.97,0.98),rgb(0.90,0.91,0.92)))
    ]
    static let key="wheelColor"
    static var current:WheelColor { all.first { $0.id == UserDefaults.standard.string(forKey:key) } ?? all[0] }
}
