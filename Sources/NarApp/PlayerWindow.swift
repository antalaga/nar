import SwiftUI
import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import NarCore
import UniformTypeIdentifiers

/// Plays a mix of photos, videos and sound, one after another.
/// → or scroll down: next. ← or scroll up: previous. Space: play or pause. ↑ ↓: jump forward or back.
@MainActor final class PlayerModel:ObservableObject {
    @Published private(set) var navigator:PlayNavigator
    @Published var image:NSImage?
    @Published var player:AVPlayer?
    @Published var preparing=false
    @Published var failure:String?
    @Published var playing=false
    @Published var time=0.0
    @Published var duration=0.0
    @Published var artwork:NSImage?
    @Published var title=""
    @Published var artist=""
    /// Loudness over the whole song, for the moving waves.
    @Published var peaks:[Float]=[]
    /// What the audio view shows: 0 the picture, 1–5 a wave style, 6 a black screen. A click on it moves on.
    @Published var visual:Int { didSet { UserDefaults.standard.set(visual,forKey:"playerVisual") } }
    /// A short note on screen after a jump, such as "+10 s".
    @Published var jumpNote:String?
    /// Zoom and pan of the photo or video. A new item starts unzoomed.
    @Published var zoom=ZoomTransform()
    /// The stage's size and its frame in the window (top-left origin), for zooming at the pointer.
    var stageFrame=CGRect.zero
    /// Sound level from 0 to 1, and mute. Both are remembered.
    @Published var volume:Float { didSet { player?.volume=volume;UserDefaults.standard.set(volume,forKey:"playerVolume") } }
    @Published var muted:Bool { didSet { player?.isMuted=muted;UserDefaults.standard.set(muted,forKey:"playerMuted") } }
    /// The playlist search: names, folders, and song and video tags, inside the chosen filter.
    @Published var search=""
    /// What the playlist shows for each file: title, artist, album, length, size. Read in the background.
    @Published private(set) var info:[URL:ItemInfo]=[:]
    private var infoTask:Task<Void,Never>?
    static let visuals=7
    private var proxy:MediaPreviewResult?
    private var token=CancellationToken()
    private var endObserver:NSObjectProtocol?
    private var generation=UUID()
    private var jumpCount=0,jumpDirection=0,lastJump=Date.distantPast
    private var noteTask:Task<Void,Never>?

    /// `visual` picks the song view without saving it (for the screen audit).
    init(items:[PlayItem],visual:Int?=nil) {
        let defaults=UserDefaults.standard
        navigator=PlayNavigator(items:items,filter:.all,shuffle:defaults.bool(forKey:"playerShuffle"),repeats:true)
        self.visual=(visual ?? defaults.integer(forKey:"playerVisual")) % Self.visuals
        volume=defaults.object(forKey:"playerVolume") as? Float ?? 1
        muted=defaults.bool(forKey:"playerMuted")
    }
    var item:PlayItem? { navigator.item }
    var shuffle:Bool {
        get { navigator.shuffle }
        set { navigator.setShuffle(newValue);UserDefaults.standard.set(newValue,forKey:"playerShuffle");objectWillChange.send() }
    }
    var filter:PlayFilter {
        get { navigator.filter }
        set { let before=navigator.current;navigator.setFilter(newValue);if navigator.current != before { load() } }
    }
    /// "3 / 12": the place in the list. The arrows go around: after the last item comes the first.
    var counter:String { let place=navigator.place;return "\(place.index) / \(place.count)" }

    func next() { if navigator.next() { load() } }
    func previous() { if navigator.previous() { load() } }
    /// A found item can be outside the filter; then the filter goes back to All so the arrows reach it.
    func jump(to index:Int) {
        guard navigator.items.indices.contains(index) else { return }
        if !navigator.filter.allows(navigator.items[index].kind) { navigator.setFilter(.all) }
        navigator.jump(to:index);load()
    }
    /// The rows of the playlist: the filtered items that match the search.
    var listed:[Int] {
        let query=search.trimmingCharacters(in:.whitespaces)
        guard !query.isEmpty else { return navigator.visible }
        return navigator.visible.filter { index in
            let url=navigator.items[index].url,tags=info[url]
            return PlaySearch.matches(query,PlaySearch.pathFields(url)+[tags?.title,tags?.artist,tags?.album].compactMap { $0 })
        }
    }
    /// The name a row shows: the song or video title from its tags, else the file name.
    func title(_ index:Int)->String {
        let url=navigator.items[index].url
        return info[url]?.title ?? url.deletingPathExtension().lastPathComponent
    }
    /// The details a row shows when the pointer rests on it.
    func details(_ index:Int)->String {
        let entry=navigator.items[index],about=info[entry.url]
        var lines=[entry.url.lastPathComponent]
        let who=[about?.artist,about?.album].compactMap { $0 }.filter { !$0.isEmpty }
        if !who.isEmpty { lines.append(who.joined(separator:" · ")) }
        var facts:[String]=[]
        if let size=about?.pixels { facts.append("\(size.width) × \(size.height)") }
        if let seconds=about?.duration,seconds>0 { facts.append(Self.clock(seconds)) }
        if let bytes=about?.bytes { facts.append(ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)) }
        if !facts.isEmpty { lines.append(facts.joined(separator:" · ")) }
        lines.append((entry.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
        return lines.joined(separator:"\n")
    }
    static func clock(_ seconds:Double)->String { let s=Int(max(0,seconds));return s >= 3600 ? String(format:"%d:%02d:%02d",s/3600,s%3600/60,s%60):String(format:"%d:%02d",s/60,s%60) }

    /// Adds files at the end of the list; the current item keeps playing.
    func add(_ urls:[URL]) {
        let before=navigator.current
        guard navigator.append(MediaPlaylist.items(from:urls))>0 else { return }
        objectWillChange.send()
        if before == nil { load() }
        readInfo()
    }
    /// Takes items out of the list. The files stay where they are.
    func remove(_ indices:Set<Int>) {
        if navigator.remove(indices) { load() } else { objectWillChange.send() }
    }
    func stopIndexing() { infoTask?.cancel();infoTask=nil }
    /// Reads the details of every file not read yet, a few at a time.
    func readInfo() {
        guard infoTask == nil else { return }
        infoTask=Task { [weak self] in
            while let self,!Task.isCancelled {
                let missing=self.navigator.items.filter { self.info[$0.url] == nil }.prefix(30)
                if missing.isEmpty { break }
                var found:[URL:ItemInfo]=[:]
                for entry in missing { found[entry.url]=await ItemInfo.read(entry) }
                if Task.isCancelled { return }
                self.info.merge(found) { $1 }
            }
            self?.infoTask=nil
        }
    }

    func togglePlay() {
        guard let player,item?.kind != .photo else { return }
        if player.rate == 0 { if duration>0,time >= duration-0.05 { player.seek(to:.zero) };player.play() } else { player.pause() }
    }
    func seek(_ seconds:Double) { player?.seek(to:CMTime(seconds:seconds,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero);time=seconds }
    /// ↑ jumps forward and ↓ back. Quick presses in a row jump further: 5, 10, 15, 30, 60 seconds.
    func jump(forward:Bool) {
        guard let player,item?.kind != .photo else { return }
        let direction=forward ? 1:-1
        if Date().timeIntervalSince(lastJump)>1.2 || direction != jumpDirection { jumpCount=0 }
        jumpCount+=1;jumpDirection=direction;lastJump=Date()
        let steps:[Double]=[5,10,15,30,60],amount=steps[min(jumpCount,steps.count)-1]
        let now=player.currentTime().seconds.isFinite ? player.currentTime().seconds:time
        let target=max(0,min(max(0,duration-0.1),now+Double(direction)*amount))
        seek(target)
        jumpNote="\(forward ? "+":"−")\(Int(amount)) s"
        noteTask?.cancel();noteTask=Task { try? await Task.sleep(nanoseconds:900_000_000);if !Task.isCancelled { jumpNote=nil } }
    }
    func nextVisual() { visual=(visual+1) % Self.visuals }

    // MARK: Zoom

    var canZoom:Bool { item?.kind == .photo || item?.kind == .video }
    /// Zooms by `factor` around `anchor` (a point in the window, top-left origin), or around the middle.
    /// The point under the anchor stays where it is, so the picture grows toward the pointer.
    func zoom(by factor:CGFloat,at anchor:CGPoint?=nil,animated:Bool) {
        guard canZoom,factor.isFinite,factor>0 else { return }
        let old=zoom.scale,new=min(ZoomTransform.maximum,max(1,old*factor))
        guard abs(new-old)>0.0001 else { return }
        let a=anchor.map { CGPoint(x:$0.x-stageFrame.midX,y:$0.y-stageFrame.midY) } ?? .zero
        let ratio=new/old
        var next=ZoomTransform(scale:new,offset:CGSize(width:a.x-(a.x-zoom.offset.width)*ratio,height:a.y-(a.y-zoom.offset.height)*ratio),animated:animated)
        next.clamp(to:stageFrame.size)
        zoom=next
        showNote("\(Int((new*100).rounded())) %")
    }
    func zoomStep(_ steps:Int) { zoom(by:pow(1.25,CGFloat(steps)),animated:true) }
    func resetZoom(animated:Bool=true) {
        guard zoom.scale != 1 || zoom.offset != .zero else { return }
        zoom=ZoomTransform(scale:1,offset:.zero,animated:animated);showNote("100 %")
    }
    /// Moves a zoomed picture. `delta` is in points, y down.
    func pan(by delta:CGSize) {
        guard zoom.scale>1 else { return }
        var next=ZoomTransform(scale:zoom.scale,offset:CGSize(width:zoom.offset.width+delta.width,height:zoom.offset.height+delta.height),animated:false)
        next.clamp(to:stageFrame.size);zoom=next
    }
    func showNote(_ text:String) {
        jumpNote=text
        noteTask?.cancel();noteTask=Task { try? await Task.sleep(nanoseconds:900_000_000);if !Task.isCancelled { jumpNote=nil } }
    }

    /// Shows the current item in the view that fits its kind.
    func load() {
        stop()
        guard let item else { return }
        let current=UUID();generation=current
        let cancel=CancellationToken();token=cancel
        title=item.url.deletingPathExtension().lastPathComponent;artist="";artwork=nil;failure=nil;time=0;duration=0;peaks=[]
        zoom=ZoomTransform()
        switch item.kind {
        case .photo:
            let url=item.url
            Task {
                let picture=await Task.detached(priority:.userInitiated) { Self.picture(url) }.value
                guard generation == current else { return }
                image=picture
                if picture == nil { failure=L10n.text("This photo could not be opened.") }
            }
        case .video,.audio:
            preparing=true
            Task {
                do {
                    // Formats macOS cannot play by itself are converted once, in the background.
                    let prepared=try await MediaPreviewEngine.prepare(item.url,token:cancel)
                    guard generation == current else { prepared.removeTemporaryFiles();return }
                    proxy=prepared;preparing=false
                    let player=AVPlayer(url:prepared.playbackURL);player.volume=volume;player.isMuted=muted;self.player=player
                    endObserver=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:player.currentItem,queue:.main) { [weak self] _ in
                        Task { @MainActor in self?.next() }
                    }
                    player.play()
                    if let length=try? await player.currentItem?.asset.load(.duration).seconds,length.isFinite,generation == current { duration=length }
                    if item.kind == .audio {
                        await readTags(prepared.originalURL,current:current)
                        let source=prepared.playbackURL
                        let found=(try? await Task.detached(priority:.utility) { try MediaPreviewEngine.waveformPeaks(source,bins:4000,token:cancel) }.value) ?? []
                        if generation == current { peaks=found }
                    }
                } catch {
                    guard generation == current,!cancel.isCancelled else { return }
                    preparing=false;failure=error.localizedDescription
                }
            }
        }
    }
    func stop() {
        token.cancel()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver);self.endObserver=nil }
        player?.pause();player?.replaceCurrentItem(with:nil);player=nil;playing=false;image=nil;preparing=false
        proxy?.removeTemporaryFiles();proxy=nil
    }
    private func readTags(_ url:URL,current:UUID) async {
        let asset=AVURLAsset(url:url)
        guard let metadata=try? await asset.load(.commonMetadata),generation == current else { return }
        for entry in metadata {
            switch entry.commonKey {
            case .commonKeyTitle?: if let value=try? await entry.load(.stringValue),!value.isEmpty { title=value }
            case .commonKeyArtist?: if let value=try? await entry.load(.stringValue) { artist=value }
            case .commonKeyArtwork?: if let data=try? await entry.load(.dataValue) { artwork=NSImage(data:data) }
            default: break
            }
        }
    }
    /// A screen-sized picture: quick to show even for very large photos. A GIF keeps its frames so it moves.
    nonisolated static func picture(_ url:URL)->NSImage? {
        if url.pathExtension.lowercased() == "gif" { return NSImage(contentsOf:url) }
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil) else { return NSImage(contentsOf:url) }
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:3200]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return NSImage(contentsOf:url) }
        return NSImage(cgImage:image,size:.zero)
    }
}

struct MediaPlayerView:View {
    @StateObject var model:PlayerModel
    @State private var controlsShown=true
    @State private var overControls=false
    @State private var dragSoFar=CGSize.zero
    @State private var hideTask:Task<Void,Never>?
    /// The list stays as it was left: open or closed, and its width.
    @State private var listShown=UserDefaults.standard.bool(forKey:"playerListShown")
    @State private var listWidth=CGFloat(min(560,max(220,UserDefaults.standard.object(forKey:"playerListWidth") as? Double ?? 300)))
    @State private var widthAtStart:CGFloat=0
    @State private var resizing=false
    @State private var dropTarget=false
    @State private var volumeShown=false
    @State private var started=false
    /// Opens with the playlist shown (for the screen audit).
    var openList=false
    @State private var pointerInList=false
    var body:some View {
        HStack(spacing:0) {
            if listShown { playlist.frame(width:listWidth).transition(.move(edge:.leading)) }
            ZStack {
                Color.black
                content.contentShape(Rectangle())
                    .background(GeometryReader { proxy in Color.clear.onAppear { model.stageFrame=proxy.frame(in:.global) }.onChange(of:proxy.frame(in:.global)) { model.stageFrame=$0 } })
                    .onTapGesture(count:2) { NSApp.keyWindow?.toggleFullScreen(nil) }
                    .onTapGesture(count:1) { NSApp.keyWindow?.makeFirstResponder(nil);if model.item?.kind == .audio { model.nextVisual() } }
                    // A zoomed picture follows a drag.
                    .gesture(DragGesture(minimumDistance:2).onChanged { drag in
                        let step=CGSize(width:drag.translation.width-dragSoFar.width,height:drag.translation.height-dragSoFar.height)
                        dragSoFar=drag.translation;model.pan(by:step)
                    }.onEnded { _ in dragSoFar = .zero },including:model.zoom.scale>1 ? .all:.subviews)
                if model.preparing { ProgressView().controlSize(.large).tint(.white) }
                if let failure=model.failure {
                    VStack(spacing:8) { Image(systemName:"exclamationmark.triangle").font(.system(size:30));Text(verbatim:failure).font(.system(size:13)) }.foregroundStyle(.white.opacity(0.8))
                }
                if let note=model.jumpNote {
                    Text(verbatim:note).font(.system(size:22,weight:.semibold,design:.rounded)).foregroundStyle(.white)
                        .padding(.horizontal,18).padding(.vertical,10).background(.ultraThinMaterial,in:Capsule())
                }
                VStack { Spacer();controls.opacity(controlsShown ? 1:0).allowsHitTesting(controlsShown) }
            }.frame(minWidth:0,maxWidth:.infinity).clipped()
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme,.dark)
        .animation(.easeOut(duration:0.18),value:listShown)
        .onContinuousHover { _ in showControls() }
        .background(PlayerKeys(onKey:{ handle($0) },onZoomEvent:{ event,anchor in zoomEvent(event,anchor:anchor) },onScroll:{ step in
            guard !pointerInList else { return false }
            showControls();if step>0 { model.next() } else { model.previous() };return true
        }))
        // Minimize keeps the player going; only closing the window stops it (see showPlayer).
        .onAppear { if !started { started=true;model.load() };showControls();if openList { var plain=Transaction();plain.disablesAnimations=true;withTransaction(plain) { listShown=true } };if PlayerProbe.active { PlayerProbe.model=model } }
        .onChange(of:model.item?.url) { _ in showControls() }
        .onChange(of:listShown) { shown in if !openList { UserDefaults.standard.set(shown,forKey:"playerListShown") } }
    }
    @ViewBuilder var content:some View {
        switch model.item?.kind {
        case .photo?:
            if let image=model.image { AnimatedImageView(image:image,zoom:model.zoom) } else { Color.clear }
        case .video?:
            if let player=model.player {
                VideoLayerView(player:player,onTime:{ model.time=$0 },onPlayback:{ model.playing=$0 },zoom:model.zoom).id(ObjectIdentifier(player))
            } else { Color.clear }
        case .audio?:
            ZStack {
                AudioVisual(model:model)
                if let player=model.player { VideoLayerView(player:player,onTime:{ model.time=$0 },onPlayback:{ model.playing=$0 }).frame(width:1,height:1).opacity(0).id(ObjectIdentifier(player)) }
            }
        case nil:
            Text("No photos, videos or music here.").foregroundStyle(.white.opacity(0.7))
        }
    }
    var controls:some View {
        // Every control keeps its place for photos, videos and songs: the slim time row is always there
        // (hidden for photos), and the two sides share the width equally so the middle stays centered.
        let timed=model.item.map { $0.kind != .photo } == true && model.duration>0
        // A button with nothing to do is greyed out and does not react: one item has no previous or next,
        // and shuffle needs at least three items to change the order.
        let count=model.navigator.place.count,canStep=count>1,canShuffle=count>2
        return VStack(spacing:4) {
            HStack(spacing:10) {
                Text(verbatim:clock(model.time)).frame(minWidth:40,alignment:.trailing)
                Slider(value:Binding(get:{ min(model.time,model.duration) },set:{ model.seek($0) }),in:0...max(0.1,model.duration)).controlSize(.regular)
                Text(verbatim:clock(model.duration)).frame(minWidth:40,alignment:.leading)
            }.font(.system(size:12,weight:.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.8)).frame(height:22).padding(.horizontal,6)
                .opacity(timed ? 1:0).allowsHitTesting(timed).accessibilityHidden(!timed)
            HStack(spacing:0) {
                HStack(spacing:6) {
                    toggle("list.bullet",on:listShown,help:"Playlist") { listShown.toggle() }
                    Text(verbatim:model.counter).font(.system(size:13,weight:.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85)).padding(.leading,4)
                }.frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:10) {
                    Button { model.previous() } label:{ Image(systemName:"backward.fill").font(.system(size:18)).frame(width:42,height:34) }
                        .help(L10n.text("Previous (← or scroll up)")).disabled(!canStep)
                    Button { model.togglePlay() } label:{ Image(systemName:model.playing ? "pause.fill":"play.fill").font(.system(size:24)).frame(width:48,height:38) }
                        .help(L10n.text("Play or pause (Space)")).disabled(model.item == nil || model.item?.kind == .photo)
                    Button { model.next() } label:{ Image(systemName:"forward.fill").font(.system(size:18)).frame(width:42,height:34) }
                        .help(L10n.text("Next (→ or scroll down)")).disabled(!canStep)
                }
                HStack(spacing:6) {
                    volumeControl
                    toggle("shuffle",on:model.shuffle && canShuffle,help:"Shuffle") { model.shuffle.toggle() }.disabled(!canShuffle)
                    toggle("arrow.up.left.and.arrow.down.right",on:false,help:"Full screen (F or double-click)") { NSApp.keyWindow?.toggleFullScreen(nil) }
                }.frame(maxWidth:.infinity,alignment:.trailing)
            }.buttonStyle(PlayerButtonStyle())
        }
        .padding(.horizontal,12).padding(.top,10).padding(.bottom,6)
        .background(Material.ultraThin.opacity(0.5),in:RoundedRectangle(cornerRadius:18,style:.continuous))
        .background(Color.black.opacity(0.1),in:RoundedRectangle(cornerRadius:18,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(Color.white.opacity(0.12),lineWidth:0.5))
        .shadow(color:.black.opacity(0.25),radius:14,y:4)
        .onHover { overControls=$0;if !$0 { showControls() } }
        .frame(maxWidth:680)
        .padding(.horizontal,20).padding(.bottom,18)
        .animation(.easeOut(duration:0.2),value:controlsShown)
    }
    /// The items in the selection, with a filter. A click plays an item.
    var playlist:some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(spacing:10) {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").font(.system(size:12)).foregroundStyle(.white.opacity(0.55))
                    TextField(L10n.text("Search"),text:$model.search).textFieldStyle(.plain).font(.system(size:13))
                    if !model.search.isEmpty {
                        Button { model.search="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.white.opacity(0.55)) }.buttonStyle(.plain).help(L10n.text("Clear the search"))
                    }
                }.padding(.horizontal,10).padding(.vertical,7).background(Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:8,style:.continuous))
                    .frame(maxWidth:.infinity)
                    .modifier(TrailingButton(symbol:"xmark",help:"Close the list") { listShown=false })
                // Only the kinds that are in the selection; nothing to choose when there is one kind.
                if !model.navigator.filters.isEmpty {
                    Picker("Show",selection:Binding(get:{ model.filter },set:{ model.filter=$0 })) {
                        ForEach(model.navigator.filters,id:\.self) { filter in LText(Self.filterTitle(filter)).tag(filter) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }.padding(12)
            Divider().overlay(Color.white.opacity(0.1))
            if model.listed.isEmpty {
                LText("Nothing found").font(.system(size:12)).foregroundStyle(.white.opacity(0.5)).frame(maxWidth:.infinity).padding(.top,24)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:2) {
                        ForEach(model.listed,id:\.self) { index in
                            PlaylistRow(model:model,index:index,onAdd:{ chooseFiles() }).id(index)
                        }
                    }.padding(8)
                }.contextMenu { Button(L10n.text("Add Files…")) { chooseFiles() } }
                .onAppear { if let current=model.navigator.current { proxy.scrollTo(current,anchor:.center) } }
                    .onChange(of:model.navigator.current) { current in if let current { withAnimation { proxy.scrollTo(current,anchor:.center) } } }
            }
        }
        .foregroundStyle(.white)
        .background(Color(white:0.09))
        .overlay(alignment:.trailing) { resizeHandle }
        .onHover { pointerInList=$0 }
        // Files dropped on the list join it at the end.
        .onDrop(of:[UTType.fileURL],isTargeted:$dropTarget) { providers in
            Self.fileURLs(providers) { urls in model.add(urls) };return true
        }
        .overlay { if dropTarget { RoundedRectangle(cornerRadius:10).strokeBorder(Color.nar,lineWidth:2).padding(4).allowsHitTesting(false) } }
        .onAppear { model.readInfo() }
        .onChange(of:model.search) { text in if !text.isEmpty { model.readInfo() } }
    }
    /// A thin strip on the list's edge: drag it to make the list wider or narrower.
    var resizeHandle:some View {
        Rectangle().fill(Color.white.opacity(resizing ? 0.25:0.001)).frame(width:6)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                .onChanged { drag in
                    if !resizing { resizing=true;widthAtStart=listWidth }
                    listWidth=min(Self.widest,max(Self.narrowest,widthAtStart+drag.translation.width))
                }
                .onEnded { _ in resizing=false;UserDefaults.standard.set(Double(listWidth),forKey:"playerListWidth") })
            .help(L10n.text("Drag to resize the list"))
    }
    static let narrowest:CGFloat=220,widest:CGFloat=560
    /// Adds photos, videos, music or folders to the end of the list.
    func chooseFiles() {
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=true;panel.allowsMultipleSelection=true
        panel.prompt=L10n.text("Add");panel.message=L10n.text("Choose photos, videos, music or folders to add to the list.")
        let done:(NSApplication.ModalResponse)->Void={ response in if response == .OK { model.add(panel.urls) } }
        if let window=NSApp.keyWindow { panel.beginSheetModal(for:window,completionHandler:done) } else { done(panel.runModal()) }
    }
    static func fileURLs(_ providers:[NSItemProvider],_ done:@escaping @MainActor ([URL])->Void) {
        let group=DispatchGroup(),lock=NSLock();var urls:[URL]=[]
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _=provider.loadObject(ofClass:URL.self) { url,_ in if let url { lock.lock();urls.append(url);lock.unlock() };group.leave() }
        }
        group.notify(queue:.main) { MainActor.assumeIsolated { done(urls) } }
    }
    static func filterTitle(_ filter:PlayFilter)->String {
        switch filter { case .all:return "All";case .photos:return "Photos";case .audio:return "Audio";case .videos:return "Videos" }
    }
    /// One speaker button. A click opens a small slider above it. For photos it is hidden but keeps its place.
    var volumeControl:some View {
        let sound=model.item?.kind != .photo
        return Button { volumeShown.toggle() } label:{
            Image(systemName:speakerSymbol).font(.system(size:16,weight:.semibold)).frame(width:36,height:32)
        }.help(L10n.text("Volume")).accessibilityLabel(L10n.text("Volume"))
            .opacity(sound ? 1:0).disabled(!sound)
            .popover(isPresented:$volumeShown,arrowEdge:.top) {
                VStack(spacing:10) {
                    Text(verbatim:"\(Int((model.muted ? 0:model.volume)*100))%").font(.system(size:11,weight:.medium).monospacedDigit()).foregroundStyle(.secondary)
                    VerticalSlider(value:Binding(get:{ Double(model.muted ? 0:model.volume) },set:{ model.volume=Float($0);if model.muted,$0>0 { model.muted=false } }))
                        .frame(width:24,height:130).accessibilityLabel(L10n.text("Volume"))
                    Button { model.muted.toggle() } label:{ Image(systemName:model.muted ? "speaker.slash.fill":"speaker.fill").frame(width:24,height:20) }
                        .buttonStyle(.plain).help(L10n.text(model.muted ? "Sound on":"Mute"))
                }.padding(.vertical,12).padding(.horizontal,10).environment(\.colorScheme,.dark)
            }
    }
    var speakerSymbol:String {
        if model.muted || model.volume<0.01 { return "speaker.slash.fill" }
        return model.volume<0.34 ? "speaker.wave.1.fill":model.volume<0.67 ? "speaker.wave.2.fill":"speaker.wave.3.fill"
    }
    func toggle(_ symbol:String,on:Bool,help:String,action:@escaping ()->Void)->some View {
        Button(action:action) { Image(systemName:symbol).font(.system(size:16,weight:.semibold)).frame(width:36,height:32) }
            .buttonStyle(PlayerButtonStyle(on:on)).help(L10n.text(help)).accessibilityLabel(L10n.text(help)).accessibilityAddTraits(on ? .isSelected:[])
    }
    func clock(_ seconds:Double)->String { let s=Int(max(0,seconds));return s >= 3600 ? String(format:"%d:%02d:%02d",s/3600,s%3600/60,s%60):String(format:"%d:%02d",s/60,s%60) }
    /// The controls show on mouse movement and fade after a few quiet seconds.
    func showControls() {
        controlsShown=true;hideTask?.cancel()
        // The same for photos, videos and songs: the bar fades after a few quiet seconds, unless the pointer
        // is on it or the list or the volume is open. Moving the pointer brings it back.
        hideTask=Task { try? await Task.sleep(nanoseconds:2_800_000_000);guard !Task.isCancelled,!overControls,!listShown,!volumeShown else { return };controlsShown=false }
    }
    /// Pinch, ⌘ or ⌥ + scroll: zoom at the pointer. Scrolling a zoomed picture moves it.
    func zoomEvent(_ event:NSEvent,anchor:CGPoint)->Bool {
        guard model.canZoom,!pointerInList else { return false }
        switch event.type {
        case .magnify:
            model.zoom(by:1+event.magnification,at:anchor,animated:false);return true
        case .scrollWheel:
            let precise=event.hasPreciseScrollingDeltas
            if !event.modifierFlags.intersection([.command,.option]).isEmpty {
                let dy=event.scrollingDeltaY
                guard dy != 0 else { return true }
                // A trackpad zooms smoothly with the fingers; a mouse wheel glides one step per notch.
                model.zoom(by:precise ? exp(dy*0.01):(dy>0 ? 1.15:1/1.15),at:anchor,animated:!precise);return true
            }
            guard model.zoom.scale>1 else { return false }
            let factor:CGFloat=precise ? 1:12
            model.pan(by:CGSize(width:event.scrollingDeltaX*factor,height:event.scrollingDeltaY*factor));return true
        default: return false
        }
    }
    func handle(_ key:PlayerKeys.Key)->Bool {
        showControls()
        switch key {
        case .zoomIn: model.zoomStep(1)
        case .zoomOut: model.zoomStep(-1)
        case .zoomReset: model.resetZoom()
        case .next: model.next()
        case .previous: model.previous()
        case .play: model.togglePlay()
        case .forward: model.jump(forward:true)
        case .back: model.jump(forward:false)
        case .fullScreen: NSApp.keyWindow?.toggleFullScreen(nil)
        case .close:
            // Esc steps back one level and never closes the player: full screen, then the volume, then the list.
            if let window=NSApp.keyWindow,window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            else if volumeShown { volumeShown=false }
            else if listShown { listShown=false }
            else { return false }
        }
        return true
    }
}

/// A small picture of a playlist item: the file's own thumbnail, or a sign for its kind.
struct PlaylistThumbnail:View {
    let url:URL
    let kind:PlayItem.Kind
    @State private var thumbnail:NSImage?
    var body:some View {
        ZStack {
            Color.white.opacity(0.08)
            if let thumbnail { Image(nsImage:thumbnail).resizable().scaledToFill().allowsHitTesting(false) }
            else { Image(systemName:kind == .photo ? "photo":kind == .video ? "film":"music.note").font(.system(size:12)).foregroundStyle(.white.opacity(0.6)) }
        }.clipped().task(id:url) {
            let request=QLThumbnailGenerator.Request(fileAt:url,size:CGSize(width:88,height:64),scale:2,representationTypes:.thumbnail)
            if let result=try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request) { thumbnail=result.nsImage }
        }
    }
}

/// A photo fitted to the window. A GIF keeps moving.
struct AnimatedImageView:NSViewRepresentable {
    let image:NSImage
    var zoom=ZoomTransform()
    /// The image view sits in a container whose layer does the zoom, so a GIF keeps moving while zoomed.
    final class Container:NSView {
        let imageView=NSImageView()
        var zoom=ZoomTransform() { didSet { if oldValue != zoom { zoom.apply(to:layer,bounds:bounds) } } }
        override init(frame:NSRect) {
            super.init(frame:frame);wantsLayer=true;layer?.masksToBounds=true
            imageView.imageScaling = .scaleProportionallyUpOrDown;imageView.animates=true;imageView.autoresizingMask=[.width,.height];imageView.frame=bounds
            addSubview(imageView)
        }
        required init?(coder:NSCoder) { fatalError() }
        override func layout() { super.layout();var still=zoom;still.animated=false;still.apply(to:layer,bounds:bounds) }
        override func hitTest(_ point:NSPoint)->NSView? { nil }
    }
    func makeNSView(context:Context)->Container {
        let view=Container();view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal);view.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        view.imageView.image=image;return view
    }
    func updateNSView(_ view:Container,context:Context) { if view.imageView.image !== image { view.imageView.image=image };view.zoom=zoom }
}

/// Zoom and pan as a layer transform. The scale is about the middle of the view; the offset is in points, y down.
struct ZoomTransform:Equatable {
    static let maximum:CGFloat=8
    var scale:CGFloat=1
    var offset=CGSize.zero
    var animated=false
    /// Keeps the picture covering the view: it cannot be pushed past its edges.
    mutating func clamp(to size:CGSize) {
        let x=max(0,(scale-1)*size.width/2),y=max(0,(scale-1)*size.height/2)
        offset=CGSize(width:min(x,max(-x,offset.width)),height:min(y,max(-y,offset.height)))
        if scale <= 1.0001 { scale=1;offset = .zero }
    }
    func matrix(bounds:CGRect,anchorPoint:CGPoint,flipped:Bool)->CATransform3D {
        let a=CGPoint(x:anchorPoint.x*bounds.width,y:anchorPoint.y*bounds.height)
        let d=CGPoint(x:bounds.midX-a.x,y:bounds.midY-a.y)
        var m=CATransform3DMakeTranslation(d.x+offset.width,d.y+(flipped ? offset.height:-offset.height),0)
        m=CATransform3DScale(m,scale,scale,1);return CATransform3DTranslate(m,-d.x,-d.y,0)
    }
    /// A view's own layer ignores implicit animation, so a glide is an explicit animation.
    func apply(to layer:CALayer?,bounds:CGRect) {
        guard let layer else { return }
        let target=matrix(bounds:bounds,anchorPoint:layer.anchorPoint,flipped:layer.isGeometryFlipped)
        CATransaction.begin();CATransaction.setDisableActions(true)
        if animated {
            let glide=CABasicAnimation(keyPath:"sublayerTransform")
            glide.fromValue=NSValue(caTransform3D:layer.presentation()?.sublayerTransform ?? layer.sublayerTransform)
            glide.toValue=NSValue(caTransform3D:target);glide.duration=0.22;glide.timingFunction=CAMediaTimingFunction(name:.easeOut)
            layer.add(glide,forKey:"zoom")
        } else { layer.removeAnimation(forKey:"zoom") }
        layer.sublayerTransform=target
        CATransaction.commit()
    }
}

/// The player's keys and the mouse wheel. → or scroll down: next. ← or scroll up: previous.
/// Space: play or pause. ↑ ↓: jump forward or back. F: full screen. Esc: leave full screen or close.
struct PlayerKeys:NSViewRepresentable {
    enum Key { case next,previous,play,forward,back,fullScreen,close,zoomIn,zoomOut,zoomReset }
    let onKey:(Key)->Bool
    /// Pinch and scroll events for zooming, with the pointer in window points (top-left origin).
    var onZoomEvent:(NSEvent,CGPoint)->Bool = { _,_ in false }
    var onScroll:(Int)->Bool = { _ in false }
    final class KeyView:NSView {
        var onKey:((Key)->Bool)?
        var onZoomEvent:((NSEvent,CGPoint)->Bool)?
        var onScroll:((Int)->Bool)?
        private func anchor(_ event:NSEvent,in window:NSWindow)->CGPoint {
            let height=window.contentView?.bounds.height ?? 0
            return CGPoint(x:event.locationInWindow.x,y:height-event.locationInWindow.y)
        }
        private var monitors:[Any]=[]
        private var stepper=ScrollStepper(pointsPerStep:60,minimumInterval:0.25)
        override func hitTest(_ point:NSPoint)->NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            monitors.forEach(NSEvent.removeMonitor);monitors=[]
            guard window != nil else { return }
            if let keys=NSEvent.addLocalMonitorForEvents(matching:.keyDown,handler:{ [weak self] event in
                guard let self,let window=self.window,event.window === window,window.isKeyWindow else { return event }
                // + − 0 (also with ⌘, and on the keypad) zoom in, out, and back to the whole picture.
                if !(window.firstResponder is NSTextView),event.modifierFlags.intersection([.control,.option]).isEmpty {
                    let zoomKey:Key?
                    switch event.keyCode { case 24,69:zoomKey = .zoomIn;case 27,78:zoomKey = .zoomOut;case 29,82:zoomKey = .zoomReset;default:zoomKey=nil }
                    if let zoomKey,self.onKey?(zoomKey) == true { return nil }
                }
                guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
                // While the search field has the cursor, keys type. Esc leaves the field.
                if window.firstResponder is NSTextView {
                    if event.keyCode == 53 { window.makeFirstResponder(nil);return nil }
                    return event
                }
                let key:Key?
                switch event.keyCode {
                case 124: key = .next
                case 123: key = .previous
                case 126: key = .forward
                case 125: key = .back
                case 49: key = .play
                case 3: key = .fullScreen
                case 53: key = .close
                default: key=nil
                }
                guard let key,self.onKey?(key) == true else { return event }
                return nil
            }) { monitors.append(keys) }
            if let pinch=NSEvent.addLocalMonitorForEvents(matching:.magnify,handler:{ [weak self] event in
                guard let self,let window=self.window,event.window === window else { return event }
                return self.onZoomEvent?(event,self.anchor(event,in:window)) == true ? nil:event
            }) { monitors.append(pinch) }
            if let wheel=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in
                guard let self,let window=self.window,event.window === window else { return event }
                if self.onZoomEvent?(event,self.anchor(event,in:window)) == true { self.stepper.reset();return nil }
                let step=self.stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
                guard step != 0 else { return event }
                return self.onScroll?(step) == true ? nil:event
            }) { monitors.append(wheel) }
        }
        deinit { monitors.forEach(NSEvent.removeMonitor) }
    }
    func makeNSView(context:Context)->KeyView { let view=KeyView();view.onKey=onKey;view.onZoomEvent=onZoomEvent;view.onScroll=onScroll;return view }
    func updateNSView(_ view:KeyView,context:Context) { view.onKey=onKey;view.onZoomEvent=onZoomEvent;view.onScroll=onScroll }
}

/// The details of one playlist file.
struct ItemInfo:Sendable {
    var title:String?
    var artist:String?
    var album:String?
    var duration:Double?
    var pixels:(width:Int,height:Int)?
    var bytes:Int64?
    static func read(_ item:PlayItem) async -> ItemInfo {
        var info=ItemInfo()
        info.bytes=(try? item.url.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init)
        if item.kind == .photo {
            if let source=CGImageSourceCreateWithURL(item.url as CFURL,nil),
               let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
               let width=properties[kCGImagePropertyPixelWidth] as? Int,let height=properties[kCGImagePropertyPixelHeight] as? Int {
                let turned=((properties[kCGImagePropertyOrientation] as? Int) ?? 1)>4
                info.pixels=turned ? (height,width):(width,height)
            }
            return info
        }
        let asset=AVURLAsset(url:item.url)
        if let time=try? await asset.load(.duration),time.seconds.isFinite { info.duration=time.seconds }
        if let metadata=try? await asset.load(.commonMetadata) {
            for entry in metadata {
                guard let value=try? await entry.load(.stringValue) else { continue }
                let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                switch entry.commonKey {
                case .commonKeyTitle?: info.title=text
                case .commonKeyArtist?: info.artist=text
                case .commonKeyAlbumName?: info.album=text
                default: break
                }
            }
        }
        return info
    }
}

/// Puts a small button after the search field.
struct TrailingButton:ViewModifier {
    let symbol:String
    let help:String
    let action:()->Void
    func body(content:Content)->some View {
        HStack(spacing:8) {
            content
            Button(action:action) {
                Image(systemName:symbol).font(.system(size:12,weight:.semibold)).frame(width:28,height:28).foregroundStyle(.white.opacity(0.75))
                    .background(Color.white.opacity(0.09),in:Circle())
            }.buttonStyle(.plain).help(L10n.text(help)).accessibilityLabel(L10n.text(help))
        }
    }
}

/// One row of the playlist: thumbnail and title. Resting the pointer on it shows the details;
/// a × button on the right takes it out of the list (the file stays).
struct PlaylistRow:View {
    @ObservedObject var model:PlayerModel
    let index:Int
    var onAdd:()->Void={}
    @State private var hovering=false
    var body:some View {
        // A removed item can be drawn once more before the list updates.
        if model.navigator.items.indices.contains(index) { row(model.navigator.items[index]) }
    }
    func row(_ entry:PlayItem)->some View {
        let current=model.navigator.current == index
        return Button { NSApp.keyWindow?.makeFirstResponder(nil);model.jump(to:index) } label:{
            HStack(spacing:10) {
                PlaylistThumbnail(url:entry.url,kind:entry.kind).frame(width:44,height:32).clipShape(RoundedRectangle(cornerRadius:5))
                Text(verbatim:model.title(index)).font(.system(size:12,weight:current ? .semibold:.regular)).lineLimit(1)
                Spacer(minLength:0)
                if hovering {
                    Button { model.remove([index]) } label:{ Image(systemName:"xmark").font(.system(size:10,weight:.bold)).frame(width:20,height:20).foregroundStyle(.white.opacity(0.7)) }
                        .buttonStyle(.plain).help(L10n.text("Remove from the list (the file stays)"))
                } else if current {
                    Image(systemName:entry.kind == .photo ? "eye.fill":"speaker.wave.2.fill").font(.system(size:10)).foregroundStyle(Color.nar)
                }
            }.padding(.horizontal,10).padding(.vertical,5)
                .background(current ? Color.white.opacity(0.12):hovering ? Color.white.opacity(0.05):Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(model.details(index))
            .onHover { hovering=$0 }
            .contextMenu {
                Button(L10n.text("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                Button(L10n.text("Remove from the List")) { model.remove([index]) }
                Divider()
                Button(L10n.text("Add Files…")) { onAdd() }
            }
    }
}

/// A vertical level slider (AppKit), for the volume pop-up.
struct VerticalSlider:NSViewRepresentable {
    @Binding var value:Double
    func makeNSView(context:Context)->NSSlider {
        let slider=NSSlider(value:value,minValue:0,maxValue:1,target:context.coordinator,action:#selector(Coordinator.changed(_:)))
        slider.isVertical=true;slider.isContinuous=true;slider.controlSize = .small;return slider
    }
    func updateNSView(_ slider:NSSlider,context:Context) { context.coordinator.value=$value;if abs(slider.doubleValue-value)>0.001 { slider.doubleValue=value } }
    func makeCoordinator()->Coordinator { Coordinator(value:$value) }
    final class Coordinator:NSObject {
        var value:Binding<Double>
        init(value:Binding<Double>) { self.value=value }
        @objc func changed(_ sender:NSSlider) { value.wrappedValue=sender.doubleValue }
    }
}

/// The player's buttons: the whole frame is clickable, a soft circle shows on hover, and they dip when pressed.
struct PlayerButtonStyle:ButtonStyle {
    var on=false
    func makeBody(configuration:Configuration)->some View { PlayerButtonLook(configuration:configuration,on:on) }
    struct PlayerButtonLook:View {
        let configuration:Configuration
        let on:Bool
        @State private var hovering=false
        @Environment(\.isEnabled) private var enabled
        var body:some View {
            configuration.label
                .foregroundStyle(on ? Color.nar:Color.white.opacity(enabled ? 0.92:0.3))
                .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.22:hovering && enabled ? 0.13:on ? 0.1:0)).padding(2))
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.92:1)
                .animation(.easeOut(duration:0.12),value:hovering)
                .onHover { hovering=$0 }
        }
    }
}
