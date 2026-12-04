import AppKit
import SwiftUI
import NarCore

/// Narplayer is the player for photos, videos and music. It is a separate app (github.com/antalaga/narplayer).
/// Nar does not include or install it. Without it, the wheel does not show Open.
enum Narplayer {
    static let page=URL(string:"https://github.com/antalaga/narplayer")!

    /// The installed app: in Applications first, else wherever macOS knows it (not in the Trash).
    /// Both the current identifier and the placeholder used before Narplayer 1.1.0 count.
    static var installedURL:URL? {
        let fm=FileManager.default
        let places=[URL(fileURLWithPath:"/Applications/Narplayer.app"),fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Narplayer.app")]
        if let found=places.first(where:{ NarplayerInstaller.isNarplayer(identifier(of:$0)) }) { return found }
        for id in NarplayerInstaller.bundleIDs {
            if let known=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
               !known.path.contains("/.Trash/"),NarplayerInstaller.isNarplayer(identifier(of:known)) { return known }
        }
        return nil
    }
    static var isInstalled:Bool { installedURL != nil }

    // Read from disk each time: Bundle caches its Info.plist, so it would miss an update.
    static func identifier(of app:URL)->String? { NarplayerInstaller.identifier(of:app) }
    static func version(of app:URL)->Int? { NarplayerInstaller.version(of:app) }

    /// Plays the files when Narplayer is installed. The wheel hides Open when it is not.
    @MainActor static func open(_ urls:[URL],onError:@escaping @MainActor (String)->Void) {
        guard let app=installedURL else { onError("Narplayer is not installed. Get it from its website.");return }
        let configuration=NSWorkspace.OpenConfiguration();configuration.activates=true
        NSWorkspace.shared.open(urls,withApplicationAt:app,configuration:configuration) { _,error in
            guard let error else { return }
            let text="Narplayer could not open the files: "+error.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { onError(text) } }
        }
    }
}

/// The state of Narplayer for the setup screens.
@MainActor final class NarplayerSetup:ObservableObject {
    enum State { case notInstalled,installed }
    @Published private(set) var state:State
    init() { state=Self.read() }
    static func read()->State { Narplayer.isInstalled ? .installed:.notInstalled }
    func refresh() { state=Self.read() }
}

/// "Download" or "Installed" for Narplayer.
struct NarplayerSetupRow:View {
    @StateObject private var setup=NarplayerSetup()
    private var installed:Bool { setup.state == .installed }
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:installed ? "checkmark.circle.fill":"circle.dashed")
                .font(.system(size:14)).foregroundStyle(installed ? NarPalette.forest:.secondary)
            LText("Narplayer").font(.system(size:13,weight:.medium))
            Spacer(minLength:8)
            if installed {
                Text(L10n.text("Installed")).font(.system(size:11,weight:.medium)).foregroundStyle(NarPalette.forest).accessibilityIdentifier("SetupNarplayerReady")
            } else {
                Button(L10n.text("Download…")) { NSWorkspace.shared.open(Narplayer.page) }.accessibilityIdentifier("SetupNarplayer")
            }
        }
        .onAppear { setup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in setup.refresh() }
    }
}
