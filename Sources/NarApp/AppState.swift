import AppKit
import SwiftUI
import NarCore

@MainActor final class AppState:NSObject,ObservableObject {
    // Cleared here rather than in a later view update, which would also drop the error of the action that changed the selection.
    @Published var inputs:[URL]=[] { didSet { if !working { outputs=[];error=nil } } }
    @Published var working=false
    @Published var progress=0.0
    @Published var progressIsDeterminate=false
    private var acceptsProgress=false
    @Published var progressLabel=""
    @Published var error:String? { didSet { if error == nil { startWaitingJob() } } }
    /// Jobs asked for while another ran. They start one after the other.
    @Published private(set) var waiting:[(operation:NarCore.Operation,options:NarCore.OperationOptions,inputs:[URL],replaceOriginals:Bool)]=[]
    /// True while a waiting job starts, so the result of the job before it stays on screen.
    private(set) var startingWaitingJob=false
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
    /// With `replaceOriginals`, each result takes its original's place and the original goes to the Trash.
    func execute(_ operation:NarCore.Operation,options:NarCore.OperationOptions = .init(),inputs:[URL]?=nil,replaceOriginals:Bool=false) {
        guard termination.allowsNewWork else { return }
        let selected=inputs ?? self.inputs
        if working { waiting.append((operation,options,selected,replaceOriginals));return }
        beginJob(operation.title)
        let cancel=token
        activeInputs=selected;if case .tool(let tool)=operation { activeTool=tool } else { activeTool=nil }
        var options=options;options.revealInFinder=UserDefaults.standard.bool(forKey:"reveal");options.replaceOriginals=replaceOriginals
        let request=ConversionRequest(inputs:selected,operation:operation,options:options)
        let bytesBefore=Self.bytes(selected)
        Task { [self] in
            // A deferred update may restart the app as soon as working becomes false.
            // Keep the job active until its outputs are committed.
            defer { finishJob() }
            // What is already on disk, kept for Undo if the job stops part way.
            let saved=SavedSoFar()
            do {
                let result=try await Task.detached(priority:.userInitiated) {
                    try ConversionEngine.runWithResult(request,token:cancel,delivered:{ saved.result.append($0) }) { [weak self] value,label in
                        Task { @MainActor in self?.receiveProgress(value,label:label,token:cancel) }
                    }
                }.value
                stopProgressUpdates();outputs=result.outputs;progress=1
                lastReplacements=result.replacements
                onSuccess?(notice(for:result,operation:operation,bytesBefore:bytesBefore))
                if options.revealInFinder,!result.outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(result.outputs) }
            } catch {
                stopProgressUpdates()
                let partial=saved.result,done=partial.outputs.count+partial.unchanged.count
                outputs=partial.outputs;lastReplacements=partial.replacements
                if !cancel.isCancelled { self.error=done == 0 ? error.localizedDescription:"\(error.localizedDescription) \(done) of \(selected.count) files were finished before this and are saved." }
                else if done > 0 {
                    var stopped=notice(for:partial,operation:operation,bytesBefore:0)
                    stopped.title="Stopped. \(done) of \(selected.count) files are finished."
                    onSuccess?(stopped)
                }
            }
        }
    }
    /// The originals the last save sent to the Trash, so Undo can bring them back.
    var lastReplacements:[Replacement]=[]
    static func bytes(_ urls:[URL])->Int64 { urls.reduce(0) { $0+Int64((try? $1.resolvingSymlinksInPath().resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) } }
    /// One sentence on what changed. A replaced original can come back with Undo.
    func notice(for result:ConversionResult,operation:NarCore.Operation,bytesBefore:Int64)->SuccessNotice {
        var compressed=false
        if case .tool(.compress)=operation { compressed=true }
        if result.outputs.isEmpty,!result.unchanged.isEmpty {
            return SuccessNotice(title:result.unchanged.count == 1 ? "Already as small as it gets.":"Already as small as they get.",detail:"Nar kept the original\(result.unchanged.count == 1 ? "":"s") as \(result.unchanged.count == 1 ? "it is":"they are").",files:result.unchanged)
        }
        let replaced=result.replacements
        var title:String
        if replaced.isEmpty { title=result.outputs.count == 1 ? "Saved a copy.":"Saved \(result.outputs.count) copies." }
        else { title=replaced.count == 1 ? "Saved. The original is in the Trash.":"Saved \(replaced.count) files. The originals are in the Trash." }
        var detail=result.outputs.count == 1 ? result.outputs[0].lastPathComponent:"\(result.outputs.count) files"
        var detailIsFileName=result.outputs.count == 1
        if compressed {
            let after=Self.bytes(result.outputs)+Self.bytes(result.unchanged)
            if bytesBefore>0,after<bytesBefore {
                let saved=Int(((1-Double(after)/Double(bytesBefore))*100).rounded())
                detail="\(ByteCountFormatter.string(fromByteCount:bytesBefore,countStyle:.file)) → \(ByteCountFormatter.string(fromByteCount:after,countStyle:.file)) · \(saved)% smaller";detailIsFileName=false
            }
        } else if replaced.count == 1,replaced[0].output.lastPathComponent != replaced[0].original.lastPathComponent {
            title="Saved as \(replaced[0].output.pathExtension.uppercased()). The original is in the Trash."
        }
        var notice=SuccessNotice(title:title,detail:detail,files:result.outputs,detailIsFileName:detailIsFileName)
        if !replaced.isEmpty { notice.undo={ [weak self] in self?.undoReplacements(replaced) } }
        return notice
    }
    func undoReplacements(_ replacements:[Replacement]) {
        do {
            for replacement in replacements.reversed() { try OriginalReplacement.undo(replacement) }
            lastReplacements=[]
            reportSuccess(SuccessNotice(title:replacements.count == 1 ? "Original restored.":"Originals restored.",detail:replacements.count == 1 ? replacements[0].original.lastPathComponent:"\(replacements.count) files",files:replacements.map(\.original),detailIsFileName:replacements.count == 1))
        } catch { self.error=error.localizedDescription }
    }
    /// Compress for folders: one ZIP next to them. The folders stay.
    func beginJob(_ label:String) {
        token=CancellationToken();acceptsProgress=true
        error=nil;outputs=[];progress=0;progressIsDeterminate=false;progressLabel=label
        activeTool=nil;activeInputs=[];working=true
        onJobStarted?()
    }
    func receiveProgress(_ value:Double,label:String,token:CancellationToken) {
        guard working,acceptsProgress,self.token === token,!token.isCancelled else { return }
        progressIsDeterminate=value.isFinite && value>=0
        if progressIsDeterminate { progress=min(0.99,max(0,value)) }
        progressLabel=label
    }
    /// Stops the running job and drops the ones that wait. Files already saved stay.
    func stopAll() { waiting=[];token.cancel() }
    func stopProgressUpdates() { acceptsProgress=false }
    func finishJob() { stopProgressUpdates();working=false;startWaitingJob() }
    /// Starts the next waiting job a moment later, after the windows have seen the last one end.
    /// An error message stays until the person closes it.
    private func startWaitingJob() {
        guard !waiting.isEmpty else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:300_000_000)
            guard let self,!self.working,self.error == nil,self.termination.allowsNewWork,!self.waiting.isEmpty else { return }
            let job=self.waiting.removeFirst()
            self.startingWaitingJob=true;defer { self.startingWaitingJob=false }
            self.execute(job.operation,options:job.options,inputs:job.inputs,replaceOriginals:job.replaceOriginals)
        }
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
                var moved:[URL:URL]=[:],failure:Error?
                do { for source in urls {
                    let target=directory.appendingPathComponent(source.lastPathComponent)
                    if target.standardizedFileURL == source.standardizedFileURL || sameFolder(source.deletingLastPathComponent(),directory) { continue }
                    moved[source]=try OutputFiles.move(source,into:directory)
                } } catch { failure=error }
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
            let opened:(NSRunningApplication?,Error?)->Void={ [weak self] _,error in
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
            shelf.onClose={ [weak self,weak shelf] in guard let shelf else { return };self?.floatShelves.removeAll{$0 === shelf} }
            floatShelves.append(shelf);shelf.showWindow(nil);reportSuccess(.action("Added to Float.",files:urls))
        }
    }
    func reportSuccess(_ notice:SuccessNotice) { error=nil;onSuccess?(notice) }
    func recordWebDownload(_ files:[URL],site:String) {
        reportSuccess(.filesReady(files))
    }
}

/// Filled by the worker while a job runs, and read only after the job ends.
private final class SavedSoFar:@unchecked Sendable { var result=ConversionResult(outputs:[]) }

// Compares folder identity, so a symlinked path or a missing trailing slash still matches.
private func sameFolder(_ a:URL,_ b:URL)->Bool {
    guard let x=try? a.resolvingSymlinksInPath().resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier,
          let y=try? b.resolvingSymlinksInPath().resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier else { return false }
    return x.isEqual(y)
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
    /// and the new extension.
    static func sendsToTrash(for inputs:[URL])->Bool {
        sendsToTrash && !inputs.isEmpty && inputs.allSatisfy { [.image,.video,.audio].contains(FileCategory.detect($0)) }
    }
}

/// Folder checks for the wheel's actions.
enum FolderInfoSize {
    static func bytes(_ urls:[URL])->Int64 { (try? FolderInfo.scan(urls).bytes) ?? 0 }
    static func containsFolder(_ urls:[URL])->Bool {
        urls.contains { url in let v=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey]);return v?.isDirectory == true && v?.isPackage != true }
    }
}
