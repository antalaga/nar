import AppKit
import ApplicationServices

/// The apps Nar opens for some jobs. Settings > General > Default apps.
enum DefaultApps {
    static let terminalKey="fileActionsTerminalApplication"
    static let mapsKey="mapsApplication"
    /// Terminal apps Nar knows. Each one opens a folder it is given.
    static let knownTerminals:[(id:String,name:String)]=[
        ("com.apple.Terminal","Terminal"),("com.googlecode.iterm2","iTerm2"),("dev.warp.Warp-Stable","Warp"),
        ("com.mitchellh.ghostty","Ghostty"),("net.kovidgoyal.kitty","kitty"),("com.github.wez.wezterm","WezTerm"),
        ("co.zeit.hyper","Hyper"),("org.tabby","Tabby"),("org.alacritty","Alacritty"),("com.termius-dmg.mac","Termius")
    ]
    static var terminal:String {
        get { UserDefaults.standard.string(forKey:terminalKey) ?? "com.apple.Terminal" }
        set { UserDefaults.standard.set(newValue,forKey:terminalKey) }
    }
    static func url(_ bundleID:String)->URL? {
        if bundleID == "com.apple.Terminal" { return URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app") }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID)
    }
    static func name(_ bundleID:String)->String {
        if let known=knownTerminals.first(where:{ $0.id == bundleID }) { return known.name }
        guard let url=url(bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
    }
    /// Installed terminal apps, plus the chosen one if it is not in the list.
    static var installedTerminals:[(id:String,name:String)] {
        var apps=knownTerminals.filter { url($0.id) != nil }
        if !apps.contains(where:{ $0.id == terminal }) { apps.append((terminal,name(terminal))) }
        return apps
    }
    /// True when the app opens a folder it is given. Termius and Alacritty do not: they start in the home folder.
    static func opensFolders(_ bundleID:String,at url:URL)->Bool {
        if ["com.apple.Terminal","com.googlecode.iterm2","dev.warp.Warp-Stable","com.mitchellh.ghostty","net.kovidgoyal.kitty","com.github.wez.wezterm","co.zeit.hyper","org.tabby"].contains(bundleID) { return true }
        if [termius,"org.alacritty"].contains(bundleID) { return false }
        guard let types=Bundle(url:url)?.object(forInfoDictionaryKey:"CFBundleDocumentTypes") as? [[String:Any]] else { return false }
        return types.contains { type in
            let content=type["LSItemContentTypes"] as? [String] ?? [],os=type["CFBundleTypeOSTypes"] as? [String] ?? []
            return content.contains { ["public.folder","public.directory","public.item"].contains($0) } || os.contains { ["fold","****"].contains($0) }
        }
    }
    /// Lets the person choose any app as the terminal. Returns its bundle identifier.
    @MainActor static func chooseApp()->String? {
        let panel=NSOpenPanel();panel.allowedContentTypes=[.application];panel.directoryURL=URL(fileURLWithPath:"/Applications");panel.prompt=L10n.text("Choose")
        guard panel.runModal() == .OK,let url=panel.url else { return nil }
        return Bundle(url:url)?.bundleIdentifier
    }

    static let termius="com.termius-dmg.mac"
    /// Termius has no link that opens a local terminal in a folder. Nar chooses File › New Local Terminal
    /// and types a cd command into it. This needs the Accessibility permission; without it, it returns false.
    @MainActor static func openTermius(at directory:URL,app:URL) async -> Bool {
        let configuration=NSWorkspace.OpenConfiguration();configuration.activates=true
        guard let running=try? await NSWorkspace.shared.openApplication(at:app,configuration:configuration),AXIsProcessTrusted() else { return false }
        let element=AXUIElementCreateApplication(running.processIdentifier)
        var item:AXUIElement?
        for _ in 0..<40 {
            item=menuItem(in:element,path:["File","New Local Terminal"])
            if item != nil { break }
            try? await Task.sleep(nanoseconds:250_000_000)
        }
        guard let item,AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else { return false }
        // Give the new terminal a moment to start its shell. Typed keys wait in the terminal until the shell reads them.
        try? await Task.sleep(nanoseconds:1_200_000_000)
        running.activate(options:[])
        let quoted="'"+directory.path.replacingOccurrences(of:"'",with:"'\\''")+"'"
        type("cd "+quoted+" && clear",to:running.processIdentifier)
        press(36,to:running.processIdentifier)
        return true
    }
    private static func children(_ element:AXUIElement)->[AXUIElement] {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,kAXChildrenAttribute as CFString,&value) == .success,let list=value as? [AXUIElement] else { return [] }
        return list
    }
    private static func title(_ element:AXUIElement)->String? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,kAXTitleAttribute as CFString,&value) == .success else { return nil }
        return value as? String
    }
    private static func menuItem(in app:AXUIElement,path:[String])->AXUIElement? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXMenuBarAttribute as CFString,&value) == .success,let bar=value else { return nil }
        var current=[bar as! AXUIElement]
        var found:AXUIElement?
        for name in path {
            // A menu bar item holds one menu; the menu holds the items.
            let candidates=current.flatMap { children($0) }.flatMap { child in title(child) == nil ? children(child):[child] }
            guard let next=candidates.first(where:{ title($0) == name }) else { return nil }
            found=next;current=[next]
        }
        return found
    }
    private static func type(_ text:String,to pid:pid_t) {
        let source=CGEventSource(stateID:.hidSystemState)
        for character in text {
            let units=Array(String(character).utf16)
            for down in [true,false] {
                guard let event=CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:down) else { continue }
                event.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
                event.postToPid(pid)
            }
        }
    }
    private static func press(_ key:CGKeyCode,to pid:pid_t) {
        let source=CGEventSource(stateID:.hidSystemState)
        for down in [true,false] { CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:down)?.postToPid(pid) }
    }

    enum Maps:String,CaseIterable { case apple,google
        var title:String { self == .apple ? "Apple Maps":"Google Maps" }
    }
    static var maps:Maps { Maps(rawValue:UserDefaults.standard.string(forKey:mapsKey) ?? "") ?? .apple }
    static func mapURL(latitude:Double,longitude:Double)->URL? {
        switch maps {
        case .apple: return URL(string:"https://maps.apple.com/?ll=\(latitude),\(longitude)&q=\(latitude),\(longitude)")
        case .google: return URL(string:"https://www.google.com/maps/search/?api=1&query=\(latitude),\(longitude)")
        }
    }
}
