import AppKit

/// The apps Nar opens for some jobs. Settings > General > Default apps.
enum DefaultApps {
    static let terminalKey="fileActionsTerminalApplication"
    static let mapsKey="mapsApplication"
    /// Terminal apps Nar knows. Each one opens a folder it is given.
    static let knownTerminals:[(id:String,name:String)]=[
        ("com.apple.Terminal","Terminal"),("com.googlecode.iterm2","iTerm2"),("dev.warp.Warp-Stable","Warp"),
        ("com.mitchellh.ghostty","Ghostty"),("net.kovidgoyal.kitty","kitty"),("com.github.wez.wezterm","WezTerm"),
        ("co.zeit.hyper","Hyper"),("org.tabby","Tabby"),("org.alacritty","Alacritty")
    ]
    static var terminal:String {
        get {
            // Termius cannot open a local terminal in a folder, so a Termius choice goes back to Terminal.
            let stored=UserDefaults.standard.string(forKey:terminalKey) ?? "com.apple.Terminal"
            return stored == "com.termius-dmg.mac" ? "com.apple.Terminal":stored
        }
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
    /// True when the app opens a folder it is given. Some, such as Alacritty or Termius, always start in the home folder.
    static func opensFolders(_ bundleID:String,at url:URL)->Bool {
        if ["com.apple.Terminal","com.googlecode.iterm2","dev.warp.Warp-Stable","com.mitchellh.ghostty","net.kovidgoyal.kitty","com.github.wez.wezterm","co.zeit.hyper","org.tabby"].contains(bundleID) { return true }
        if ["com.termius-dmg.mac","org.alacritty"].contains(bundleID) { return false }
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
