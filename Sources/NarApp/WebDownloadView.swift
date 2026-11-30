import AppKit
import SwiftUI
import NarCore

@MainActor final class WebDownloadModel:ObservableObject {
    @Published var linkText=""
    @Published var info:WebMediaInfo?
    @Published var mode:WebDownloadMode = .video
    @Published var maximumHeight=0
    @Published var inspecting=false
    @Published var downloading=false
    @Published var error:String? { didSet { errorDetails=nil } }
    @Published var errorDetails:String?
    @Published var completed:[URL]=[]
    @Published var selectedPhotos=Set<Int>()
    @Published var shortcutAvailable=false
    @Published var destination:URL
    /// The playlist the link belongs to, once Nar has read it.
    @Published var playlist:WebPlaylist?
    @Published var wholePlaylist=false
    @Published var checkingPlaylist=false
    @Published var showSongs=false
    /// A playlist download in progress: the song now, its progress, and the songs saved so far.
    @Published var run:PlaylistRun?
    struct PlaylistRun:Equatable { var index=0,total=0,title="",percent=0.0,speed="",eta="";var saved:[String]=[] }
    let state:AppState
    private var inspection:Task<Void,Never>?
    private var inspectionToken=CancellationToken()
    private var revision=UUID()
    private var pendingMode:WebDownloadMode?
    init(state:AppState) {
        self.state=state
        destination=UserDefaults.standard.string(forKey:"webDownloadDestination").map{URL(fileURLWithPath:$0,isDirectory:true)} ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0]
    }
    func open(_ url:URL?,mode:WebDownloadMode) {
        guard !downloading,let url else { return }
        pendingMode=mode;linkText=url.absoluteString;inspect()
    }
    func editedLink() {
        guard !downloading else { return }
        inspection?.cancel();inspectionToken.cancel();revision=UUID();inspecting=false;info=nil;error=nil;completed=[];pendingMode=nil
        playlist=nil;wholePlaylist=false;checkingPlaylist=false;run=nil;showSongs=false
    }
    func pasteLink() {
        guard !downloading else { return }
        guard let url=WebLinkPayload.clipboardLink() else { error="Copy a video share link or an image address first.";return }
        pendingMode=nil;linkText=url.absoluteString;inspect()
    }
    func inspect() {
        guard !downloading else { return }
        inspection?.cancel();inspectionToken.cancel();inspectionToken=CancellationToken();revision=UUID()
        let current=revision,token=inspectionToken
        info=nil;completed=[];error=nil;inspecting=false;playlist=nil;wholePlaylist=false;checkingPlaylist=false
        let url:URL
        do { url=try WebDownloadEngine.link(linkText) } catch { self.error=error.localizedDescription;return }
        inspecting=true
        inspection=Task { [weak self] in
            do {
                let found=try await WebDownloadEngine.inspect(url,token:token)
                guard let self,self.revision==current,!Task.isCancelled else { return }
                self.info=found;self.maximumHeight=0;self.selectedPhotos=Set(found.photos.map(\.id))
                if found.kind == .image { self.linkText=found.url.absoluteString }
                self.mode=found.modes.contains(self.pendingMode ?? .video) ? (self.pendingMode ?? .video):(found.modes.first ?? .original)
                self.pendingMode=nil;self.error=nil;self.inspecting=false
                if found.photos.isEmpty,!found.direct,WebDownloadEngine.looksLikePlaylist(url) {
                    self.checkingPlaylist=true
                    let list=try? await WebDownloadEngine.playlist(for:url,token:token)
                    guard self.revision==current,!Task.isCancelled else { return }
                    self.playlist=list;self.checkingPlaylist=false
                }
            } catch {
                guard let self,self.revision==current,!token.isCancelled,!Task.isCancelled else { return }
                self.error=error.localizedDescription;self.errorDetails=(error as? WebDownloadFailure)?.details;self.inspecting=false
            }
        }
    }
    /// Saves the songs one by one into a folder named after the playlist, and shows each as it is done.
    func downloadPlaylist(_ info:WebMediaInfo,playlist:WebPlaylist) {
        let mode=mode,maximum=maximumHeight>0 ? maximumHeight:nil,folder=destination,total=playlist.count
        downloading=true;error=nil;completed=[];run=PlaylistRun(total:total)
        state.beginJob("Starting the playlist…")
        let token=state.token
        Task { [state] in
            defer { downloading=false;state.finishJob() }
            do {
                let files=try await WebDownloadEngine.downloadPlaylist(info.url,mode:mode,maximumHeight:maximum,destination:folder,limit:total,token:token) { event in
                    Task { @MainActor [weak self] in self?.apply(event,token:token) }
                }
                state.stopProgressUpdates();state.outputs=files;state.inputs=files;state.progress=1;completed=files
                if files.count<total { error="\(total-files.count) of \(total) items could not be downloaded. They may be private or removed." }
                state.recordWebDownload(files,site:info.url.host ?? "Web")
            } catch {
                state.stopProgressUpdates()
                self.error=token.isCancelled ? "Stopped. The songs that were done are kept.":error.localizedDescription
                if !token.isCancelled { self.errorDetails=(error as? WebDownloadFailure)?.details;state.error=error.localizedDescription }
            }
        }
    }
    func apply(_ event:PlaylistEvent,token:CancellationToken) {
        guard var current=run else { return }
        switch event {
        case .item(let index,let total,let title): current.index=index;current.total=max(total,current.total);current.title=title;current.percent=0;current.speed="";current.eta=""
        case .progress(let percent,let speed,let eta): current.percent=percent;current.speed=speed;current.eta=eta
        case .saved(let file): current.saved.append(file.lastPathComponent);current.percent=100
        }
        run=current
        let total=Double(max(1,current.total)),done=Double(max(0,current.index-1))+current.percent/100
        state.receiveProgress(min(1,done/total),label:current.index>0 ? "Item \(current.index) of \(current.total) · \(current.title)":"Starting the playlist…",token:token)
    }
    func cancelInspection() { inspection?.cancel();inspectionToken.cancel();revision=UUID();inspecting=false }
    func configurationChanged() { guard !downloading else { return };completed=[];error=nil }
    func selectPhotos(_ ids:Set<Int>) { guard !downloading else { return };selectedPhotos=ids;configurationChanged() }
    func chooseDestination() {
        guard !downloading else { return }
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.directoryURL=destination;panel.prompt=L10n.text("Save Downloads Here")
        if panel.runModal() == .OK,let url=panel.url { do { try FolderAccessPreferences.add([url]);configurationChanged();destination=url;UserDefaults.standard.set(url.path,forKey:"webDownloadDestination") } catch { self.error=error.localizedDescription } }
    }
    func download() {
        guard let info,!downloading,!state.working,state.termination.allowsNewWork,info.photos.isEmpty || !selectedPhotos.isEmpty else { return }
        let whole=wholePlaylist && playlist != nil
        if whole,let playlist {
            // A playlist can hold far more than it seems, so Nar asks first.
            let alert=NSAlert();alert.messageText=L10n.text("Download the whole playlist?")
            alert.informativeText=L10n.text("“\(playlist.title)” has \(playlist.count) items. Nar saves all of them in a new folder named after the playlist. This can take a long time and use a lot of space.")
            alert.addButton(withTitle:L10n.text("Download \(playlist.count) items"));alert.addButton(withTitle:L10n.text("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if whole,let playlist { downloadPlaylist(info,playlist:playlist);return }
        let mode=mode,maximum=maximumHeight>0 ? maximumHeight:nil,folder=destination
        let selection=info.photos.isEmpty ? nil:selectedPhotos
        downloading=true;error=nil;completed=[]
        state.beginJob("Starting download…")
        let token=state.token
        Task { [state] in
            defer { downloading=false;state.finishJob() }
            do {
                let files=try await WebDownloadEngine.download(info,mode:mode,maximumHeight:maximum,destination:folder,selectedPhotos:selection,playlist:whole,token:token) { [weak state] fraction,label in
                    Task { @MainActor in state?.receiveProgress(fraction,label:label,token:token) }
                }
                state.stopProgressUpdates();state.outputs=files;state.inputs=files;state.progress=1;completed=files
                state.recordWebDownload(files,site:info.url.host ?? "Web")
            } catch {
                state.stopProgressUpdates();self.error=token.isCancelled ? "Download cancelled. No partial files were kept.":error.localizedDescription
                if !token.isCancelled { self.errorDetails=(error as? WebDownloadFailure)?.details }
                if !token.isCancelled { state.error=error.localizedDescription }
            }
        }
    }
}

struct WebDownloadView:View {
    @ObservedObject var model:WebDownloadModel
    @ObservedObject var state:AppState
    @Environment(\.locale) private var locale
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:14) {
                WindowCloseButton().frame(width:34,height:34)
                ZStack {
                    WindowDragRegion()
                    HStack(spacing:12) {
                        Image(systemName:"arrow.down.circle.fill").font(.system(size:26)).foregroundStyle(Color.nar)
                        VStack(alignment:.leading,spacing:4) { Text("Download from the web").font(.system(size:21,weight:.bold,design:.rounded));Text("Paste a link to a video, audio file, or image.").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                    }.allowsHitTesting(false)
                }.frame(height:50)
            }.padding(22)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    HStack(spacing:10) {
                        TextField("Paste a video share link or image address",text:Binding(get:{model.linkText},set:{ if model.linkText != $0 { model.linkText=$0;model.editedLink() } })).textFieldStyle(.roundedBorder).onSubmit { if model.info != nil { model.download() } else { model.inspect() } }.disabled(model.downloading).accessibilityLabel("Media link")
                        Button { model.pasteLink() } label:{Label("Paste",systemImage:"doc.on.clipboard")}.disabled(model.downloading)
                    }
                    if model.inspecting {
                        HStack { ProgressView().controlSize(.small);Text("Finding the media…").font(.callout);Spacer();Button("Cancel") { model.cancelInspection() } }
                    }
                    if let info=model.info {
                        HStack(spacing:16) {
                            Group {
                                if let thumbnail=info.thumbnail {
                                    AsyncImage(url:thumbnail) { image in image.resizable().scaledToFill() } placeholder:{ Image(systemName:"play.rectangle").font(.system(size:26)).foregroundStyle(Color.nar) }
                                        .frame(width:118,height:66).clipShape(RoundedRectangle(cornerRadius:12,style:.continuous)).contentShape(Rectangle())
                                } else {
                                    Image(systemName:info.kind == .image ? "photo":info.kind == .audio ? "waveform":"play.rectangle").font(.system(size:30)).foregroundStyle(Color.nar).frame(width:66,height:66).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:17))
                                }
                            }
                            VStack(alignment:.leading,spacing:6) {
                                Text(info.title).font(.system(size:16,weight:.semibold,design:.rounded)).lineLimit(3).textSelection(.enabled)
                                Text(details(info)).font(.caption).foregroundStyle(.secondary)
                            };Spacer(minLength:0)
                        }.padding(17).narCard()
                        if !info.photos.isEmpty {
                            VStack(alignment:.leading,spacing:12) {
                                HStack {
                                    Text("Select photos").font(.headline);Spacer()
                                    Button("All") { model.selectPhotos(Set(info.photos.map(\.id))) }
                                    Button("None") { model.selectPhotos([]) }
                                }
                                if info.skippedVideoCount>0 { LText("\(info.skippedVideoCount) video items are not included. Only photos will be saved.").font(.caption).foregroundStyle(.secondary) }
                                Text("Saved in post order in a new Instagram folder.").font(.caption).foregroundStyle(.secondary)
                                ForEach(info.photos) { photo in
                                    Toggle(isOn:Binding(get:{model.selectedPhotos.contains(photo.id)},set:{ selected in
                                        var ids=model.selectedPhotos;if selected { ids.insert(photo.id) } else { ids.remove(photo.id) };model.selectPhotos(ids)
                                    })) {
                                        HStack(spacing:12) {
                                            AsyncImage(url:photo.url) { image in image.resizable().scaledToFit() } placeholder:{Image(systemName:"photo").foregroundStyle(.secondary)}
                                                .frame(width:88,height:76).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:8))
                                            VStack(alignment:.leading,spacing:4) {
                                                Text("Photo \(photo.id)").font(.callout.weight(.semibold))
                                                if let width=photo.width,let height=photo.height { Text("\(width) × \(height)").font(.caption).foregroundStyle(.secondary) }
                                            };Spacer()
                                        }
                                    }.toggleStyle(.checkbox)
                                }
                            }.padding(17).narCard().disabled(model.downloading)
                        }
                        if model.checkingPlaylist {
                            HStack(spacing:8) { ProgressView().controlSize(.small);LText("Checking the playlist…").font(.caption).foregroundStyle(.secondary) }
                        }
                        if let playlist=model.playlist {
                            VStack(alignment:.leading,spacing:6) {
                                HStack(spacing:8) {
                                    Toggle(isOn:$model.wholePlaylist) { LText("Whole playlist · \(playlist.count) items").font(.system(size:12,weight:.semibold)) }.toggleStyle(.checkbox)
                                    Spacer()
                                    Button { model.showSongs.toggle() } label:{ LText(model.showSongs ? "Hide list":"Show list").font(.system(size:11)) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                                }
                                Text(verbatim:playlist.title).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                                if model.showSongs {
                                    ScrollView {
                                        VStack(alignment:.leading,spacing:3) {
                                            ForEach(Array(playlist.titles.enumerated()),id:\.offset) { index,title in
                                                Text(verbatim:"\(index+1).  \(title)").font(.system(size:11)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                            }
                                        }
                                    }.frame(maxHeight:140)
                                }
                            }.padding(.horizontal,14).padding(.vertical,10).narCard().disabled(model.downloading)
                        }
                        if info.modes.count>1 {
                            VStack(alignment:.leading,spacing:8) {
                                LText("SAVE AS").font(.system(size:9,weight:.bold,design:.rounded)).foregroundStyle(.secondary)
                                ChipRow(options:info.modes.map { ($0,$0.title) },selection:$model.mode,minimumWidth:140)
                            }.disabled(model.downloading)
                        }
                        if model.mode == .video,(info.heights.max() ?? 0)>720 {
                            Picker("Video quality",selection:$model.maximumHeight) {
                                Text("Best available").tag(0)
                                if (info.heights.max() ?? 0)>1080 { Text("Up to 1080p").tag(1080) }
                                if (info.heights.max() ?? 0)>720 { Text("Up to 720p").tag(720) }
                            }.disabled(model.downloading)
                        }
                    }
                    HStack(spacing:10) {
                        Image(systemName:"folder").foregroundStyle(.secondary)
                        VStack(alignment:.leading,spacing:3) { Text("SAVE TO").font(.system(size:9,weight:.bold,design:.rounded)).foregroundStyle(.secondary);Text((model.destination.path as NSString).abbreviatingWithTildeInPath).font(.caption).lineLimit(2).textSelection(.enabled) }
                        Spacer();Button("Change…") { model.chooseDestination() }.disabled(model.downloading)
                    }.padding(15).narCard()
                    if let run=model.run,model.downloading || !run.saved.isEmpty {
                        VStack(alignment:.leading,spacing:8) {
                            if model.downloading {
                                HStack(spacing:6) {
                                    Text(verbatim:run.index>0 ? "\(run.index) / \(run.total)":"…").font(.system(size:12,weight:.semibold).monospacedDigit())
                                    Text(verbatim:run.title).font(.system(size:12)).lineLimit(1)
                                    Spacer()
                                    Text(verbatim:[run.index>0 ? "\(Int(run.percent))%":"",run.speed,run.eta].filter { !$0.isEmpty }.joined(separator:" · ")).font(.system(size:11).monospacedDigit()).foregroundStyle(.secondary)
                                }
                                JobProgressBar(state:state)
                            }
                            if !run.saved.isEmpty {
                                ScrollView {
                                    VStack(alignment:.leading,spacing:3) {
                                        ForEach(Array(run.saved.enumerated()),id:\.offset) { _,name in
                                            Label { Text(verbatim:name).lineLimit(1) } icon:{ Image(systemName:"checkmark").foregroundStyle(NarPalette.goldInk) }.font(.system(size:11))
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.frame(maxHeight:150)
                            }
                        }.padding(14).narCard()
                    } else if model.downloading {
                        VStack(alignment:.leading,spacing:9) { HStack { LText(state.progressLabel).font(.caption);Spacer();if state.progressIsDeterminate { Text(Int(state.progress*100),format:.percent).font(.caption.monospacedDigit()) } };JobProgressBar(state:state) }
                    }
                    if !model.completed.isEmpty,model.run == nil { Label("Saved",systemImage:"checkmark.circle.fill").foregroundStyle(NarPalette.forest);Text(model.completed.map(\.lastPathComponent).joined(separator:"\n")).font(.caption).textSelection(.enabled) }
                    if let error=model.error { Label { LText(error) } icon:{ Image(systemName:"exclamationmark.circle") }.font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true) }
                    if let details=model.errorDetails {
                        DisclosureGroup {
                            VStack(alignment:.leading,spacing:8) {
                                Text(verbatim:details).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                Button("Copy details") { NSPasteboard.general.clearContents();NSPasteboard.general.setString(details,forType:.string) }
                            }.padding(.top,6)
                        } label:{ LText("Details").font(.caption) }
                    }
                    if state.working,!model.downloading { Text("Another task is running. Your link is ready when it finishes.").font(.caption).foregroundStyle(.secondary) }
                    LText(model.shortcutAvailable ? "Public links only. Copy a link and press ⌃⇧D, or drag it with ⌘.":"Public links only. Drag a link with ⌘ to download it.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(24)
            }
            Divider()
            HStack {
                if model.downloading { Button("Cancel download") { state.token.cancel() } }
                Spacer()
                if !model.completed.isEmpty { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(model.completed) }.buttonStyle(NarButtonStyle(.primary)) }
                else if let info=model.info { Button(model.wholePlaylist && model.playlist != nil ? "Download \(model.playlist?.count ?? 0) items":!info.photos.isEmpty ? photoDownloadTitle:model.mode == .audioMP3 ? "Download MP3":info.kind == .image ? "Download image":"Download") { model.download() }.buttonStyle(NarButtonStyle(.primary)).disabled(model.downloading || state.working || (!info.photos.isEmpty && model.selectedPhotos.isEmpty)) }
                else { Button("Check link") { model.inspect() }.buttonStyle(NarButtonStyle(.primary)).disabled(model.linkText.isEmpty || model.inspecting) }
            }.padding(20)
        }.onChange(of:model.mode) { _ in model.configurationChanged() }.onChange(of:model.maximumHeight) { _ in model.configurationChanged() }.frame(minWidth:620,minHeight:520).background(NarPalette.canvas).tint(.nar).buttonStyle(NarButtonStyle(.secondary,compact:true))
    }
    /// One key per count form.
    var photoDownloadTitle:LocalizedStringKey { model.selectedPhotos.count==0 ? "Download 0 photos":model.selectedPhotos.count==1 ? "Download 1 photo":"Download \(model.selectedPhotos.count) photos" }
    @AppStorage("appLanguage") private var language="en"
    func details(_ info:WebMediaInfo)->String {
        var details=[info.site,AppLocalization.text(info.kind.rawValue.capitalized,language:language)]
        if !info.photos.isEmpty { details.append(AppLocalization.text(info.photos.count==1 ? "1 photo":"\(info.photos.count) photos",language:language)) }
        if let width=info.imageWidth,let height=info.imageHeight { details.append("\(width) × \(height)") }
        if let duration=info.duration { details.append("\(Int(duration)/60):\(String(format:"%02d",Int(duration)%60))") }
        if let height=info.heights.max() { details.append("\(height)p") }
        if let bytes=info.byteCount { details.append(bytes.formatted(.byteCount(style:.file).locale(locale))) }
        return details.joined(separator:" · ")
    }
}
