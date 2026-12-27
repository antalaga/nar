import Foundation
import CryptoKit

/// The processor family a downloaded tool must be built for. Apple Silicon keeps
/// the original folder names; Intel gets its own folders so tools copied between
/// Macs (for example by Migration Assistant) are never used on the wrong processor.
public enum ToolArchitecture:Sendable {
    case appleSilicon,intel
    public static var current:ToolArchitecture {
        #if arch(arm64)
        return .appleSilicon
        #else
        return .intel
        #endif
    }
    var folderSuffix:String { self == .appleSilicon ? "":"-intel" }
}

/// One upstream download. `kind` is "binary" (a zip holding one executable whose
/// hash is checked), "archive" (a zip whose own hash is checked) or nil (a bare file).
struct ToolPackage:Equatable {
    let name:String,url:String,digest:String,kind:String?
}

/// Public packages keep large upstream runtimes outside the signed app bundle.
/// Setup acquires exact upstream versions, verifies hashes, stages them and only
/// then publishes a complete tool directory. No credential store is involved.
public enum ExternalToolSetup {
    public static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nar/Tools", isDirectory:true)
    }
    public static func executable(_ name:String)->URL? {
        let relative:String
        switch name {
        case "ffmpeg","ffprobe","yt-dlp","deno": relative="\(mediaFolderName())/\(name)"
        case "soffice": relative="\(officeFolderName())/LibreOffice.app/Contents/MacOS/soffice"
        default:return nil
        }
        let url=root.appendingPathComponent(relative)
        return usable(url) ? url:nil
    }
    private static func folder(_ group:ToolGroup)->URL {
        root.appendingPathComponent(group == .media ? mediaFolderName():officeFolderName(),isDirectory:true)
    }
    static func mediaFolderName(_ architecture:ToolArchitecture = .current)->String { "media-v1"+architecture.folderSuffix }
    static func officeFolderName(_ architecture:ToolArchitecture = .current)->String { "office-26.8.1"+architecture.folderSuffix }
    /// True when Nar has its own copy of the group. A system copy is not Nar's to remove.
    public static func manages(_ group:ToolGroup)->Bool { FileManager.default.fileExists(atPath:folder(group).path) }
    /// Removes only Nar's copy. A system copy in Applications or Homebrew stays.
    public static func remove(_ group:ToolGroup) throws {
        let folder=folder(group)
        guard FileManager.default.fileExists(atPath:folder.path) else { return }
        try FileManager.default.removeItem(at:folder)
    }
    private static func usable(_ url:URL)->Bool {
        guard let values=try? url.resolvingSymlinksInPath().resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]) else{return false}
        return FileManager.default.isExecutableFile(atPath:url.path) && values.isRegularFile == true && (values.fileSize ?? 0)>0
    }
    /// Replaces the installed yt-dlp with the latest official release. The release's
    /// published SHA2-256SUMS is checked before the old file is replaced.
    public static func updateYtDlp(token:CancellationToken,progress:@escaping @Sendable (Double?,String)->Void) async throws {
        try token.check();try Task.checkCancellation()
        let fm=FileManager.default,folder=root.appendingPathComponent(mediaFolderName(),isDirectory:true)
        let target=folder.appendingPathComponent("yt-dlp")
        guard usable(target) else { throw NarError.missingDependency("Media tools; install them in Settings › Formats.") }
        guard let sums=URL(string:"https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS"),
              let binary=URL(string:"https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos") else { throw NarError.failed("The yt-dlp address is not valid.") }
        progress(0.05,"Checking the latest yt-dlp…")
        let (data,response)=try await NetworkSession.ephemeral.data(from:sums)
        guard (response as? HTTPURLResponse)?.statusCode == 200,let text=String(data:data,encoding:.utf8),
              let expected=text.split(separator:"\n").compactMap({ line -> String? in
                  let parts=line.split(separator:" ",omittingEmptySubsequences:true)
                  guard parts.count==2,parts[1]=="yt-dlp_macos",parts[0].count==64 else { return nil }
                  return String(parts[0]).lowercased()
              }).first else { throw NarError.failed("Nar could not read the yt-dlp checksums.") }
        let stage=folder.appendingPathComponent(".yt-dlp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at:stage) }
        try await CheckedToolDownload.fetch(binary,to:stage,maximum:100*1024*1024) { fraction in
            progress(fraction.map{0.1+$0*0.85},"Downloading yt-dlp…")
        }
        let bytes=try Data(contentsOf:stage)
        let digest=SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
        guard digest==expected else { throw NarError.failed("The yt-dlp download did not match its published checksum.") }
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:stage.path)
        try token.check()
        let backup=folder.appendingPathComponent(".yt-dlp-old-\(UUID().uuidString)")
        if fm.fileExists(atPath:target.path) { try fm.moveItem(at:target,to:backup) }
        do { try fm.moveItem(at:stage,to:target) }
        catch { if fm.fileExists(atPath:backup.path) { try? fm.moveItem(at:backup,to:target) };throw error }
        try? fm.removeItem(at:backup)
        progress(1,"yt-dlp is up to date.")
    }

    public static var status:ToolSetupStatus { ToolSetupStatus { try? Dependencies.executable($0) } }
    public static var mediaReady:Bool { status.mediaReady }
    /// True only when Nar has its own yt-dlp copy to replace. A system copy is updated by its package.
    public static var managesYtDlp:Bool { executable("yt-dlp") != nil }
    public static var officeReady:Bool { status.officeReady }
    public static func installMedia(token:CancellationToken,progress:@escaping @Sendable (Double?,String)->Void) async throws {
        try token.check();try Task.checkCancellation()
        if mediaReady { progress(1,"Media tools are ready.");return }
        let fm=FileManager.default;try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let stage=root.appendingPathComponent(".media-\(UUID().uuidString)",isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:stage) }
        let packages=mediaPackages()
        for (index,package) in packages.enumerated() {
            try token.check();try Task.checkCancellation()
            let archive=stage.appendingPathComponent("download-\(index)")
            try await CheckedToolDownload.fetch(URL(string:package.url)!,to:archive,maximum:400*1024*1024) { fraction in
                progress(fraction.map{(Double(index)+$0)/Double(packages.count)},"Downloading \(package.name)…")
            }
            if package.kind != "binary" { try verify(archive,digest:package.digest) }
            let output=stage.appendingPathComponent(package.name)
            if package.kind != nil {
                let unpack=stage.appendingPathComponent("unpack-\(index)",isDirectory:true)
                try ArchiveCodec.extract(archive,into:unpack,token:token)
                let candidate=unpack.appendingPathComponent(package.name)
                let values=try candidate.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                guard values.isRegularFile == true,values.isSymbolicLink != true else { throw NarError.failed("Upstream package has no regular \(package.name) executable.") }
                if package.kind == "binary" { try verify(candidate,digest:package.digest) }
                try fm.moveItem(at:candidate,to:output);try fm.removeItem(at:unpack)
            } else { try fm.moveItem(at:archive,to:output) }
            try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:output.path)
            if fm.fileExists(atPath:archive.path) { try fm.removeItem(at:archive) }
        }
        try token.check();try Task.checkCancellation()
        let target=root.appendingPathComponent(mediaFolderName(),isDirectory:true)
        try ToolInstallation.publish(stage,to:target) { directory in ["ffmpeg","ffprobe","yt-dlp","deno"].allSatisfy { usable(directory.appendingPathComponent($0)) } }
        progress(1,"Media tools are ready.")
    }
    public static func installOffice(token:CancellationToken,progress:@escaping @Sendable (Double?,String)->Void) async throws {
        try token.check();try Task.checkCancellation()
        if officeReady { progress(1,"Office tools are ready.");return }
        let fm=FileManager.default;try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let stage=root.appendingPathComponent(".office-\(UUID().uuidString)",isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false);defer { try? fm.removeItem(at:stage) }
        let image=stage.appendingPathComponent("LibreOffice.dmg")
        try await firstAvailable(officeSources(),token:token) { source in
            try? fm.removeItem(at:image)
            try await CheckedToolDownload.fetch(source,to:image,maximum:400*1024*1024) { progress($0.map{$0*0.8},"Downloading LibreOffice 26.8.1…") }
            try verify(image,digest:officeDigest())
        }
        try token.check();try Task.checkCancellation();progress(nil,"Verifying and preparing office tools…")
        let mount=stage.appendingPathComponent("mount",isDirectory:true);try fm.createDirectory(at:mount,withIntermediateDirectories:false)
        try ProcessRunner.run(URL(fileURLWithPath:"/usr/bin/hdiutil"),["attach","-nobrowse","-readonly","-mountpoint",mount.path,image.path],token:token)
        defer { _ = try? ProcessRunner.run(URL(fileURLWithPath:"/usr/bin/hdiutil"),["detach",mount.path]) }
        let content=stage.appendingPathComponent("content",isDirectory:true);try fm.createDirectory(at:content,withIntermediateDirectories:false)
        try ProcessRunner.run(URL(fileURLWithPath:"/usr/bin/ditto"),[mount.appendingPathComponent("LibreOffice.app").path,content.appendingPathComponent("LibreOffice.app").path],token:token)
        try token.check();try Task.checkCancellation()
        let target=root.appendingPathComponent(officeFolderName(),isDirectory:true)
        try ToolInstallation.publish(content,to:target) { usable($0.appendingPathComponent("LibreOffice.app/Contents/MacOS/soffice")) }
        progress(1,"Office tools are ready.")
    }
    /// Exact upstream downloads for each processor. Every digest comes from the
    /// publisher: the OSXExperts download page, the Deno and yt-dlp release assets,
    /// and the `.sha256` file beside each LibreOffice DMG.
    /// Intel FFmpeg is 8.0 because OSXExperts publishes no newer Intel build.
    static func mediaPackages(_ architecture:ToolArchitecture = .current)->[ToolPackage] {
        let ytDlp=ToolPackage(name:"yt-dlp",url:"https://github.com/yt-dlp/yt-dlp/releases/download/2026.08.19/yt-dlp_macos",digest:"0f192b7ec147ab6288885d6351d9ab67367640029b4377576ef46dd79cf7b202",kind:nil)
        switch architecture {
        case .appleSilicon:
            return [
                ToolPackage(name:"ffmpeg",url:"https://www.osxexperts.net/ffmpeg91arm.zip",digest:"f3cc9de031a39020b7285a62667b951949a0377483b7cbf708c7126234fda34f",kind:"binary"),
                ToolPackage(name:"ffprobe",url:"https://www.osxexperts.net/ffprobe91arm.zip",digest:"a663dbfafcd144f441834bc4af50077ccb969b635775612e5eddb6574f2caed0",kind:"binary"),
                ytDlp,
                ToolPackage(name:"deno",url:"https://github.com/denoland/deno/releases/download/v2.9.7/deno-aarch64-apple-darwin.zip",digest:"5cd46d6268f6f78f5d88bdc7159d20bd44cdaa4b3303474839f87ec6fe7ae25c",kind:"archive")
            ]
        case .intel:
            return [
                ToolPackage(name:"ffmpeg",url:"https://www.osxexperts.net/ffmpeg80intel.zip",digest:"df3f1e3facdc1ae0ad0bd898cdfb072fbc9641bf47b11f172844525a05db8d11",kind:"binary"),
                ToolPackage(name:"ffprobe",url:"https://www.osxexperts.net/ffprobe80intel.zip",digest:"5228e651e2bd67bb55819b27f6138351587b16d2b87446007bf35b7cf930d891",kind:"binary"),
                ytDlp,
                ToolPackage(name:"deno",url:"https://github.com/denoland/deno/releases/download/v2.9.7/deno-x86_64-apple-darwin.zip",digest:"95daaff11c116a52ad54785e7914c8e9c9cdcaba793c5ed929c74ca2d8e6259a",kind:"archive")
            ]
        }
    }
    /// The Document Foundation removes a release from `stable/` once newer ones
    /// ship; its archive keeps the same DMG permanently. Both must match the pinned hash.
    static func officeSources(_ architecture:ToolArchitecture = .current)->[URL] {
        let folder=architecture == .appleSilicon ? "aarch64":"x86_64",file=architecture == .appleSilicon ? "aarch64":"x86-64"
        return [
            URL(string:"https://downloadarchive.documentfoundation.org/libreoffice/old/26.8.1.1/mac/\(folder)/LibreOffice_26.8.1.1_MacOS_\(file).dmg")!,
            URL(string:"https://download.documentfoundation.org/libreoffice/stable/26.8.1/mac/\(folder)/LibreOffice_26.8.1_MacOS_\(file).dmg")!
        ]
    }
    static func officeDigest(_ architecture:ToolArchitecture = .current)->String {
        architecture == .appleSilicon ? "ca074e0b13571efb30a31fc531c5f95e997030637325e5d5de92d67aefdf0dfc":"4c7464313a529e9074400cbcdc894fc40ac4ef9421ded03b16b5a78d12cb155e"
    }
    /// Tries each source in order and stops at the first that succeeds. A
    /// cancellation is never treated as a failed source.
    static func firstAvailable<Source>(_ sources:[Source],token:CancellationToken,attempt:(Source) async throws->Void) async throws {
        var last:Error=NarError.failed("No upstream download source is configured.")
        for source in sources {
            try token.check();try Task.checkCancellation()
            do { try await attempt(source);return }
            catch {
                try token.check();try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                if case NarError.cancelled=error { throw error }
                last=error
            }
        }
        throw last
    }
    private static func verify(_ file:URL,digest:String) throws {
        let input=try FileHandle(forReadingFrom:file);defer{try? input.close()};var hasher=SHA256()
        while let bytes=try input.read(upToCount:1024*1024),!bytes.isEmpty {hasher.update(data:bytes)}
        let actual=hasher.finalize().map{String(format:"%02x",$0)}.joined()
        guard actual == digest else {throw NarError.failed("The upstream download checksum did not match. Nothing was installed.")}
    }
}

private final class CheckedToolDownload:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    private let target:URL;private let maximum:Int64;private let progress:@Sendable (Double?)->Void
    private var continuation:CheckedContinuation<Void,Error>?;private var failure:Error?
    private init(target:URL,maximum:Int64,progress:@escaping @Sendable (Double?)->Void) { self.target=target;self.maximum=maximum;self.progress=progress }
    static func fetch(_ url:URL,to target:URL,maximum:Int64,progress:@escaping @Sendable (Double?)->Void) async throws {
        let delegate=CheckedToolDownload(target:target,maximum:maximum,progress:progress)
        let session=URLSession(configuration:.ephemeral,delegate:delegate,delegateQueue:nil)
        let task=session.downloadTask(with:url)
        defer{session.finishTasksAndInvalidate()}
        try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
                delegate.continuation=continuation
                if Task.isCancelled {continuation.resume(throwing:CancellationError());delegate.continuation=nil;return}
                task.resume()
            }
        },onCancel:{task.cancel()})
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(request.url?.scheme == "https" ? request:nil) }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesWritten>maximum || totalBytesExpectedToWrite>maximum {failure=NarError.failed("The upstream download exceeds its size limit.");downloadTask.cancel();return}
        progress(totalBytesExpectedToWrite>0 ? Double(totalBytesWritten)/Double(totalBytesExpectedToWrite):nil)
    }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {
        do {
            guard let response=downloadTask.response as? HTTPURLResponse,(200...299).contains(response.statusCode),response.url?.scheme == "https" else {throw NarError.failed("The upstream server did not return a successful HTTPS download.")}
            let size=try location.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard size>0,size<=maximum else {throw NarError.failed("The upstream download has an invalid size.")}
            try FileManager.default.moveItem(at:location,to:target)
        }catch{failure=error}
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        guard let continuation else{return};self.continuation=nil
        if let failure=failure ?? error {continuation.resume(throwing:failure)}else{continuation.resume()}
    }
}
