import AppKit
import SwiftUI
import NarCore

@MainActor final class AppState:NSObject,ObservableObject {
    // Cleared here rather than in a later view update, which would also drop the error of the action that changed the selection.
    @Published var inputs:[URL]=[] { didSet { if !working { outputs=[];error=nil } } }
    @Published var working=false
    @Published var progress=0.0
    @Published var progressIsDeterminate=false
    var acceptsProgress=false
    @Published var progressLabel=""
    @Published var error:String? { didSet { if oldValue != nil, error == nil { failedJobID = nil; startWaitingJob() }
        // Every problem shows, also one that does not come from a job, such as a failed AirDrop.
        if error != nil { onJobError?() }
    } }
    @Published var queue = JobQueue()
    var waiting: [ConversionJob] { queue.waiting }
    @Published var activity: [JobRecord] = []
    @Published var failedJobID: UUID?
    var pendingStart: Task<Void, Never>?
    /// The job at work, and the last one that finished well. An editor closes after its own save.
    @Published var runningJob: UUID?
    var savedJob: UUID?
    /// The full text from the tool that failed. The error card shows it as a tooltip.
    var errorDetails = ""
    var startingWaitingJob = false
    var onJobError: (() -> Void)?
    @Published var outputs:[URL]=[]
    @Published var activeTool:ToolKind?
    @Published var activeInputs:[URL]=[]
    @Published var settingsSection:SettingsSection = .general
    var token=CancellationToken()
    /// Pending once SIGTERM asked Nar to quit; no job starts after that.
    var termination=TerminationRequest()
    var onOpenWheel:(()->Void)?
    var onWebDownload:((URL?,WebDownloadMode)->Void)?
    @Published var webShortcutAvailable=false
    var onShowTool:((ToolKind)->Void)?
    /// The media and Office tools, shared by Settings › Tools and quit handling.
    let toolSetup=ToolSetupModel()
    /// Opens the player for photos, videos and sound.
    var onPlay:(([URL])->Void)?
    /// Opens a Chat About This window for these items.
    var onChat:(([URL])->Void)?
    var onInfo:(([URL])->Void)?
    /// Opens the result window for a text action on selected text.
    var onTextAction:((TextAction,String)->Void)?
    var onEPUBOptions:(()->Void)?
    var onJobStarted:(()->Void)?
    var onSuccess:((SuccessNotice)->Void)?
    var toolWindows:[NSWindow]=[]
    var floatShelves:[FloatShelfController]=[]
    private var windowObservers:[ObjectIdentifier:NSObjectProtocol]=[:]
    private var sharingService:NSSharingService?
    func retainToolWindow(_ window:NSWindow) {
        toolWindows.append(window);let id=ObjectIdentifier(window)
        windowObservers[id]=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { [weak self] _ in Task { @MainActor in guard let self else { return };self.toolWindows.removeAll{ObjectIdentifier($0)==id};if let token=self.windowObservers.removeValue(forKey:id) { NotificationCenter.default.removeObserver(token) } } }
    }
    func select(_ operation:NarCore.Operation,options:NarCore.OperationOptions? = nil,immediate:Bool=false) {
        var settings=options ?? OperationOptions()
        if options == nil,case .convert(let format)=operation { settings=FormatPreferences.shared.options(for:format) }
        if case .convert("epub")=operation,inputs.allSatisfy({FileCategory.detect($0) == .pdf}),!immediate { onEPUBOptions?();return }
        if case .tool(let kind)=operation,!immediate,!([.muteVideo,.extractArchive,.createPDF,.splitPDF].contains(kind)) {
            onShowTool?(kind);return
        }
        // Every conversion saves the same way, as chosen in Settings. By default the result takes
        // the original's place, the original goes to the Trash, and Undo brings it back.
        var replace=false
        if case .convert=operation,!inputs.isEmpty { replace=ConversionOriginal.sendsToTrash(for:inputs) }
        execute(operation,options:settings,replaceOriginals:replace)
    }
    func perform(_ action:FileAction,urls:[URL]?=nil) {
        let urls=urls ?? inputs
        guard !urls.isEmpty else { return }
        // Not a tool job: its error must not show in the editor of the last one.
        if !working { activeTool=nil;activeInputs=[] }
        switch action {
        case .open:
            onPlay?(urls)
        case .chat:
            onChat?(urls)
        case .info:
            onInfo?(urls)
        case .copyPath:
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(urls.map(\.path).joined(separator:"\n"),forType:.string) { reportSuccess(.action("File paths copied.",files:urls)) }
            else { error="Could not copy the selected file paths." }
        case .airDrop:
            if let service=NSSharingService(named:.sendViaAirDrop),service.canPerform(withItems:urls) { sharingService=service;service.delegate=self;service.perform(withItems:urls) }
            else { error="AirDrop is unavailable on this Mac." }
        case .move:
            let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.prompt=L10n.text("Move Here")
            NSApp.activate(ignoringOtherApps:true)
            if panel.runModal() == .OK,let directory=panel.url {
                if !urls.allSatisfy({ OutputFiles.sameDisk($0,directory) }) { moveToOtherDisk(urls,directory);break }
                var moved:[URL:URL]=[:],failure:Error?
                for source in urls where !OutputFiles.sameFolder(source.deletingLastPathComponent(),directory) {
                    do { moved[source]=try OutputFiles.move(source,into:directory) } catch { if failure == nil { failure=error } }
                }
                // Point the selection at the moved files first: changing it clears the previous result, not this one.
                inputs=inputs.map{moved[$0] ?? $0}
                if let failure { self.error=failure.localizedDescription } else { reportSuccess(.action("Files moved.",files:urls.map{moved[$0] ?? $0})) }
            }
        case .terminal:
            let directory=((try? urls[0].resourceValues(forKeys:[.isDirectoryKey]).isDirectory) ?? false) ? urls[0] : urls[0].deletingLastPathComponent()
            let bundleID=DefaultApps.terminal,name=DefaultApps.name(bundleID)
            guard let app=DefaultApps.url(bundleID) else { error="\(name) is not installed. Choose another terminal in Settings.";break }
            // Some terminals always start in the home folder. For them Nar copies a cd command to paste.
            let opensFolder=DefaultApps.opensFolders(bundleID,at:app)
            if !opensFolder {
                let quoted="'"+directory.path.replacingOccurrences(of:"'",with:"'\\''")+"'"
                NSPasteboard.general.clearContents();NSPasteboard.general.setString("cd "+quoted,forType:.string)
            }
            let configuration=NSWorkspace.OpenConfiguration();configuration.activates=true
            let opened:@Sendable (NSRunningApplication?,Error?)->Void={ [weak self] _,error in
                Task { @MainActor in
                    if let error { self?.error=error.localizedDescription }
                    else { self?.reportSuccess(.action(opensFolder ? "Opened in \(name).":"Opened \(name). The cd command is copied: paste it to go to the folder.",files:[directory])) }
                }
            }
            if opensFolder { NSWorkspace.shared.open([directory],withApplicationAt:app,configuration:configuration,completionHandler:opened) }
            else { NSWorkspace.shared.openApplication(at:app,configuration:configuration,completionHandler:opened) }
        case .float:
            // An open Float takes the new files, unless Settings asks for a new Float each time.
            if (UserDefaults.standard.string(forKey:"floatWheelBehavior") ?? "addToExisting")=="addToExisting",let existing=floatShelves.reversed().first(where:{$0.window?.isVisible == true}) {
                existing.append(urls);existing.setExpanded(true);existing.showWindow(nil);reportSuccess(.action("Added to Float.",files:urls));return
            }
            let shelf=FloatShelfController(urls:urls)
            shelf.onMoveToOtherDisk={ [weak self] urls,folder in self?.moveToOtherDisk(urls,folder) }
            shelf.onClose={ [weak self,weak shelf] in guard let shelf else { return };self?.floatShelves.removeAll{$0 === shelf} }
            floatShelves.append(shelf);shelf.showWindow(nil);reportSuccess(.action("Added to Float.",files:urls))
        }
    }
    /// A move to another disk copies every byte, so it runs as a job with progress and Stop.
    func moveToOtherDisk(_ urls:[URL],_ folder:URL) {
        var options=OperationOptions();options.outputDirectory=folder
        execute(.move,options:options,inputs:urls)
    }
    func reportSuccess(_ notice:SuccessNotice) { error=nil;onSuccess?(notice) }
    func recordWebDownload(_ files:[URL],site:String) {
        remember(JobRecord(title: site, detail: "Download", files: files))
        reportSuccess(.filesReady(files))
    }
}

extension AppState:NSSharingServiceDelegate {
    nonisolated func sharingService(_ sharingService:NSSharingService,didShareItems items:[Any]) {
        let files=items.compactMap{$0 as? URL}
        Task { @MainActor [weak self] in self?.sharingService=nil;self?.reportSuccess(.action("Shared with AirDrop.",files:files)) }
    }
    nonisolated func sharingService(_ sharingService:NSSharingService,didFailToShareItems items:[Any],error:Error) {
        let description=(error as NSError).code == NSUserCancelledError ? nil:error.localizedDescription
        Task { @MainActor [weak self] in self?.error=description;self?.sharingService=nil }
    }
}

enum FileAction:String,CaseIterable {
    /// Open shows photos, videos and music in Nar's player.
    /// Chat opens a conversation with the AI about the chosen files and folders.
    /// Metadata (size, counts, dates) shows when the selection has a folder.
    case open,chat,info,airDrop,float,move,copyPath,terminal
    var title:String { switch self { case .info:return "Metadata";case .open:return "Open";case .chat:return "Chat About This";case .airDrop:return "AirDrop";case .float:return "Float";case .move:return "Move";case .copyPath:return "Copy Path";case .terminal:return "Terminal" } }
    var symbol:String { switch self { case .info:return "tag";case .open:return "play.rectangle";case .chat:return "bubble.left.and.text.bubble.right";case .airDrop:return "dot.radiowaves.left.and.right";case .float:return "rectangle.on.rectangle";case .move:return "folder";case .copyPath:return "link";case .terminal:return "terminal" } }
}

/// What a conversion does with the original: the Settings choice. Moving it to the Trash is the default.
enum ConversionOriginal {
    static let key="conversionOriginal"
    static let trash="trash",keep="keep"
    static var sendsToTrash:Bool { (UserDefaults.standard.string(forKey:key) ?? trash) != keep }
    /// The choice covers photos, videos and music. Documents (PDF, Word, Pages, EPUB, spreadsheets,
    /// slides, text) always keep their original: the result is saved next to it with the same name
    /// and the new extension. So do camera RAW and Photoshop files: a photo made from them holds less.
    static func sendsToTrash(for inputs:[URL])->Bool {
        sendsToTrash && !inputs.isEmpty && inputs.allSatisfy { [.image,.video,.audio].contains(FileCategory.detect($0)) && !["raw","psd"].contains(FeatureCatalog.normalizedExtension($0)) }
    }
}

/// Folder checks for the wheel's actions.
enum FolderInfoSize {
    static func bytes(_ urls:[URL])->Int64 { (try? FolderInfo.scan(urls).bytes) ?? 0 }
    static func containsFolder(_ urls:[URL])->Bool {
        urls.contains { url in let v=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey]);return v?.isDirectory == true && v?.isPackage != true }
    }
}
