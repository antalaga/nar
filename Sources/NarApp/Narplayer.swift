import AppKit
import SwiftUI
import NarCore

/// Narplayer is the player for photos, videos and music. It is a separate app (github.com/antalaga/narplayer).
/// The wheel's Open action plays files in it. Nar carries a copy (Contents/Resources/Narplayer.zip)
/// and installs it from the Welcome page or from Set up tools.
enum Narplayer {
    static let bundleID=NarplayerInstaller.bundleID

    /// The installed app: in Applications first, else wherever macOS knows it (not in the Trash).
    static var installedURL:URL? {
        let fm=FileManager.default
        let places=[URL(fileURLWithPath:"/Applications/Narplayer.app"),fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Narplayer.app")]
        if let found=places.first(where:{ identifier(of:$0) == bundleID }) { return found }
        guard let known=NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID),
              !known.path.contains("/.Trash/"),identifier(of:known) == bundleID else { return nil }
        return known
    }
    static var isInstalled:Bool { installedURL != nil }

    /// The copy inside Nar, and its build number. Nil when Nar was built without Narplayer.
    static var bundledArchive:URL? { Bundle.main.url(forResource:"Narplayer",withExtension:"zip") }
    static var bundledVersion:Int? { (Bundle.main.object(forInfoDictionaryKey:"NarplayerBundledVersion") as? String).flatMap { Int($0) } }
    /// True when the copy inside Nar is newer than the installed one.
    static var updateAvailable:Bool {
        guard let installed=installedURL.flatMap(version),let bundled=bundledVersion else { return false }
        return bundled>installed
    }

    // Read from disk each time: Bundle caches its Info.plist, so it would miss an update.
    static func identifier(of app:URL)->String? { NarplayerInstaller.identifier(of:app) }
    static func version(of app:URL)->Int? { NarplayerInstaller.version(of:app) }

    /// Plays the files in Narplayer. A folder plays the media inside it.
    @MainActor static func open(_ urls:[URL],onError:@escaping @MainActor (String)->Void) {
        guard let app=installedURL else { onError("Narplayer is not installed. Install it in Set up tools.");return }
        let configuration=NSWorkspace.OpenConfiguration();configuration.activates=true
        NSWorkspace.shared.open(urls,withApplicationAt:app,configuration:configuration) { _,error in
            guard let error else { return }
            let text="Narplayer could not open the files: "+error.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { onError(text) } }
        }
    }

    /// Installs the copy inside Nar into Applications and tells macOS about it.
    static func install(archive:URL) throws -> URL {
        let target=try NarplayerInstaller.install(archive:archive,into:NarplayerInstaller.defaultFolder())
        LSRegisterURL(target as CFURL,true)
        return target
    }
}

/// The state of Narplayer for the setup screens.
@MainActor final class NarplayerSetup:ObservableObject {
    enum State { case notIncluded,notInstalled,update,installed }
    @Published private(set) var state:State
    @Published private(set) var working=false
    @Published private(set) var problem:String?
    init() { state=Self.read() }
    static func read()->State {
        if Narplayer.isInstalled { return Narplayer.updateAvailable ? .update:.installed }
        return Narplayer.bundledArchive == nil ? .notIncluded:.notInstalled
    }
    func refresh() { if !working { state=Self.read() } }
    func install() {
        guard !working,let archive=Narplayer.bundledArchive else { return }
        working=true;problem=nil
        Task {
            do { _=try await Task.detached(priority:.userInitiated) { try Narplayer.install(archive:archive) }.value }
            catch { problem=error.localizedDescription }
            working=false;state=Self.read()
            NotificationCenter.default.post(name:.toolSetupChanged,object:nil)
        }
    }
}

/// Install, update or "Installed" for Narplayer. `compact` is the short form for the Welcome page.
struct NarplayerSetupRow:View {
    @StateObject private var setup=NarplayerSetup()
    var compact=false
    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 8:12) {
            if compact {
                LText(setup.state == .installed ? "Narplayer plays photos, videos and music with the wheel’s Open action.":"Install Narplayer to play photos, videos and music with the wheel’s Open action.").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
                Label("Narplayer",systemImage:"play.rectangle").font(.headline)
                LText("The player for photos, videos and music. The wheel’s Open action plays files in it. It also works on its own. About 3 MB.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            switch setup.state {
            case .installed:
                Label("Narplayer installed",systemImage:"checkmark.circle.fill").font(compact ? .system(size:12,weight:.medium):.body)
                    .foregroundStyle(NarPalette.forest).accessibilityIdentifier("SetupNarplayerReady")
            case .notInstalled,.update:
                HStack(spacing:10) {
                    Button { setup.install() } label:{ LText(setup.state == .update ? "Update Narplayer":"Install Narplayer") }
                        .buttonStyle(NarButtonStyle(compact ? .secondary:.primary,compact:compact)).disabled(setup.working).accessibilityIdentifier("SetupNarplayer")
                    if setup.working { ProgressView().controlSize(.small) }
                }
            case .notIncluded:
                LText("This copy of Nar does not include Narplayer.").font(.callout).foregroundStyle(.secondary)
            }
            if let problem=setup.problem { Text(verbatim:problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true) }
        }
        .onAppear { setup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in setup.refresh() }
    }
}
