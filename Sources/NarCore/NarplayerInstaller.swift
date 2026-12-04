import Foundation

/// Reads Narplayer's identity and installs it for the QA fixtures. Nar no longer ships Narplayer.
public enum NarplayerInstaller {
    public static let bundleID="com.antalaga.narplayer"
    /// The placeholder identifier used before Narplayer 1.1.0. Copies with it still count as Narplayer.
    public static let legacyBundleID="local.narplayer.app"
    public static let bundleIDs=[bundleID,legacyBundleID]
    public static func isNarplayer(_ identifier:String?)->Bool { identifier.map { bundleIDs.contains($0) } ?? false }

    /// Applications, or ~/Applications when Applications cannot be written.
    public static func defaultFolder() throws -> URL {
        let fm=FileManager.default
        let system=URL(fileURLWithPath:"/Applications",isDirectory:true)
        if fm.isWritableFile(atPath:system.path) { return system }
        let personal=fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)
        try fm.createDirectory(at:personal,withIntermediateDirectories:true)
        return personal
    }

    /// Unpacks Narplayer.app into `folder` and replaces an older Narplayer there. It refuses to replace
    /// a different app with the same name. The person already trusted Nar, so the copy does not keep a
    /// quarantine mark. Returns the installed app.
    public static func install(archive:URL,into folder:URL) throws -> URL {
        let fm=FileManager.default
        let stage=fm.temporaryDirectory.appendingPathComponent("narplayer-install-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:stage) }
        let unzip=Process();unzip.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
        unzip.arguments=["-x","-k","--noqtn",archive.path,stage.path]
        unzip.standardError=FileHandle.nullDevice
        try unzip.run();unzip.waitUntilExit()
        let app=stage.appendingPathComponent("Narplayer.app")
        guard unzip.terminationStatus == 0,isNarplayer(identifier(of:app)) else { throw NarError.failed("The Narplayer copy inside Nar is damaged. Build Nar again.") }
        let target=folder.appendingPathComponent("Narplayer.app")
        if (try? target.checkResourceIsReachable()) == true {
            guard isNarplayer(identifier(of:target)) else { throw NarError.failed("Another app named Narplayer is in \(folder.path). Move it away and try again.") }
            _=try fm.replaceItemAt(target,withItemAt:app)
        } else {
            try fm.moveItem(at:app,to:target)
        }
        return target
    }

    public static func identifier(of app:URL)->String? {
        guard let info=NSDictionary(contentsOf:app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return info["CFBundleIdentifier"] as? String
    }
    public static func version(of app:URL)->Int? {
        guard let info=NSDictionary(contentsOf:app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (info["CFBundleVersion"] as? String).flatMap { Int($0) }
    }
}
