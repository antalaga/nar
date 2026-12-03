import AppKit
import NarCore

/// What Nar can tell a helper without sending files, keys or personal paths.
@MainActor enum Diagnostics {
    static var text:String {
        let bundle=Bundle.main
        let version=bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Development"
        let build=bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
        let tools=ExternalToolSetup.status
        let ai=AIConnectionStore.shared
        return [
            "Nar \(version) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Media tools: \(tools.mediaReady ? "installed":"not installed")",
            "Office tools: \(tools.officeReady ? "installed":"not installed")",
            "Narplayer: \(Narplayer.isInstalled ? "installed":"not installed")",
            "AI: \(ai.activeKind?.title ?? "off")",
            "Updates: off"
        ].joined(separator:"\n")
    }
}
