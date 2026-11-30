import SwiftUI
import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import NarCore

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
    /// The playlist search: names, folders, and song and video tags, inside the chosen filter.
    @Published var search=""
    /// Title, artist and album of each song or video, read once when the search is first used.
    @Published private var tags:[Int:String]=[:]
    private var tagsTask:Task<Void,Never>?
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
        navigator=PlayNavigator(items:items,filter:.all,shuffle:defaults.bool(forKey:"playerShuffle"),repeats:defaults.object(forKey:"playerRepeat") as? Bool ?? true)
        self.visual=(visual ?? defaults.integer(forKey:"playerVisual")) % Self.visuals
    }
    var item:PlayItem? { navigator.item }
    var shuffle:Bool {
        get { navigator.shuffle }
        set { navigator.setShuffle(newValue);UserDefaults.standard.set(newValue,forKey:"playerShuffle");objectWillChange.send() }
    }
    var repeats:Bool {
        get { navigator.repeats }
        set { navigator.repeats=newValue;UserDefaults.standard.set(newValue,forKey:"playerRepeat");objectWillChange.send() }
    }
    var filter:PlayFilter {
        get { navigator.filter }
        set { let before=navigator.current;navigator.setFilter(newValue);if navigator.current != before { load() } }
    }
    var counter:String {
        let place=navigator.place
        let kind=item.map { ["photo":"Photo","video":"Video","audio":"Audio"][$0.kind.rawValue] ?? "" } ?? ""
        return "\(place.index) / \(place.count) · \(L10n.text(kind))"
    }

    func next() { if navigator.next() { load() } }
    func previous() { if navigator.previous() { load() } }
    /// A found item can be outside the filter; then the filter goes back to All so the arrows reach it.
    func jump(to index:Int) {
        guard navigator.items.indices.contains(index) else { return }
        if !navigator.filter.allows(navigator.items[index].kind) { navigator.setFilter(.all) }
        navigator.jump(to:index);load()
    }
    /// The rows of the playlist: the filtered items, or every item that matches the search.
    var listed:[Int] {
        let query=search.trimmingCharacters(in:.whitespaces)
        guard !query.isEmpty else { return navigator.visible }
        return navigator.visible.filter { PlaySearch.matches(query,PlaySearch.pathFields(navigator.items[$0].url)+[tags[$0] ?? ""]) }
    }
    func stopIndexing() { tagsTask?.cancel() }
    func indexTags() {
        guard tagsTask == nil else { return }
        let entries=Array(navigator.items.enumerated()).filter { $0.element.kind != .photo }
        tagsTask=Task { [weak self] in
            var found:[Int:String]=[:]
            for (n,(index,entry)) in entries.enumerated() {
                if Task.isCancelled { return }
                let asset=AVURLAsset(url:entry.url)
                var words:[String]=[]
                if let metadata=try? await asset.load(.commonMetadata) {
                    for item in metadata where [.commonKeyTitle,.commonKeyArtist,.commonKeyAlbumName,.commonKeyCreator].contains(item.commonKey) {
                        if let value=try? await item.load(.stringValue) { words.append(value) }
                    }
                }
                if !words.isEmpty { found[index]=words.joined(separator:" ") }
                if n%40 == 39 || n == entries.count-1 { self?.tags.merge(found) { $1 };found=[:] }
            }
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

    /// Shows the current item in the view that fits its kind.
    func load() {
        stop()
        guard let item else { return }
        let current=UUID();generation=current
        let cancel=CancellationToken();token=cancel
        title=item.url.deletingPathExtension().lastPathComponent;artist="";artwork=nil;failure=nil;time=0;duration=0;peaks=[]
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
                    let player=AVPlayer(url:prepared.playbackURL);self.player=player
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
    @State private var hideTask:Task<Void,Never>?
    @State private var listShown=false
    /// Opens with the playlist shown (for the screen audit).
    var openList=false
    @State private var pointerInList=false
    var body:some View {
        HStack(spacing:0) {
            if listShown { playlist.frame(width:300).transition(.move(edge:.leading)) }
            ZStack {
                Color.black
                content.contentShape(Rectangle())
                    .onTapGesture(count:2) { NSApp.keyWindow?.toggleFullScreen(nil) }
                    .onTapGesture(count:1) { NSApp.keyWindow?.makeFirstResponder(nil);if model.item?.kind == .audio { model.nextVisual() } }
                if model.preparing { ProgressView().controlSize(.large).tint(.white) }
                if let failure=model.failure {
                    VStack(spacing:8) { Image(systemName:"exclamationmark.triangle").font(.system(size:30));Text(verbatim:failure).font(.system(size:13)) }.foregroundStyle(.white.opacity(0.8))
                }
                if let note=model.jumpNote {
                    Text(verbatim:note).font(.system(size:22,weight:.semibold,design:.rounded)).foregroundStyle(.white)
                        .padding(.horizontal,18).padding(.vertical,10).background(.ultraThinMaterial,in:Capsule())
                }
                VStack { Spacer();controls.opacity(controlsShown ? 1:0) }
            }.frame(minWidth:0,maxWidth:.infinity).clipped()
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme,.dark)
        .animation(.easeOut(duration:0.18),value:listShown)
        .onContinuousHover { _ in showControls() }
        .background(PlayerKeys(onKey:{ handle($0) },onScroll:{ step in
            guard !pointerInList else { return false }
            showControls();if step>0 { model.next() } else { model.previous() };return true
        }))
        .onAppear { model.load();showControls();if openList { var plain=Transaction();plain.disablesAnimations=true;withTransaction(plain) { listShown=true } };if PlayerProbe.active { PlayerProbe.model=model } }
        .onDisappear { model.stop();model.stopIndexing() }
        .onChange(of:model.item?.url) { _ in showControls() }
    }
    @ViewBuilder var content:some View {
        switch model.item?.kind {
        case .photo?:
            if let image=model.image { AnimatedImageView(image:image) } else { Color.clear }
        case .video?:
            if let player=model.player {
                VideoLayerView(player:player,onTime:{ model.time=$0 },onPlayback:{ model.playing=$0 }).id(ObjectIdentifier(player))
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
        VStack(spacing:10) {
            if let kind=model.item?.kind,kind != .photo,model.duration>0 {
                HStack(spacing:10) {
                    Text(verbatim:clock(model.time)).font(.system(size:11).monospacedDigit())
                    Slider(value:Binding(get:{ min(model.time,model.duration) },set:{ model.seek($0) }),in:0...max(0.1,model.duration)).controlSize(.small)
                    Text(verbatim:clock(model.duration)).font(.system(size:11).monospacedDigit())
                }
            }
            HStack(spacing:14) {
                toggle("list.bullet",on:listShown,help:"Playlist") { listShown.toggle() }
                Text(verbatim:model.counter).font(.system(size:12,weight:.medium).monospacedDigit()).frame(minWidth:110,alignment:.leading)
                Spacer()
                Button { model.previous() } label:{ Image(systemName:"backward.fill").frame(width:28,height:24) }.help(L10n.text("Previous (← or scroll up)"))
                Button { model.togglePlay() } label:{ Image(systemName:model.playing ? "pause.fill":"play.fill").font(.system(size:18)).frame(width:36,height:28) }.help(L10n.text("Play or pause (Space)")).disabled(model.item?.kind == .photo)
                Button { model.next() } label:{ Image(systemName:"forward.fill").frame(width:28,height:24) }.help(L10n.text("Next (→ or scroll down)"))
                Spacer()
                toggle("shuffle",on:model.shuffle,help:"Shuffle") { model.shuffle.toggle() }
                toggle("repeat",on:model.repeats,help:"Repeat") { model.repeats.toggle() }
                Button { NSApp.keyWindow?.toggleFullScreen(nil) } label:{ Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:24,height:24) }.help(L10n.text("Full screen (F or double-click)"))
            }.buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal,18).padding(.vertical,12)
        .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .padding(16)
        .animation(.easeOut(duration:0.2),value:controlsShown)
    }
    /// The items in the selection, with a filter. A click plays an item.
    var playlist:some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(spacing:10) {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").font(.system(size:12)).foregroundStyle(.white.opacity(0.55))
                    TextField(L10n.text("Search names, folders, artists"),text:$model.search).textFieldStyle(.plain).font(.system(size:13))
                    if !model.search.isEmpty {
                        Button { model.search="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.white.opacity(0.55)) }.buttonStyle(.plain).help(L10n.text("Clear the search"))
                    }
                }.padding(.horizontal,10).padding(.vertical,7).background(Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:8,style:.continuous))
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
                            let entry=model.navigator.items[index],current=model.navigator.current == index
                            Button { NSApp.keyWindow?.makeFirstResponder(nil);model.jump(to:index) } label:{
                                HStack(spacing:10) {
                                    PlaylistThumbnail(url:entry.url,kind:entry.kind).frame(width:44,height:32).clipShape(RoundedRectangle(cornerRadius:5))
                                    Text(verbatim:entry.url.deletingPathExtension().lastPathComponent).font(.system(size:12,weight:current ? .semibold:.regular)).lineLimit(1)
                                    Spacer(minLength:0)
                                    if current { Image(systemName:"speaker.wave.2.fill").font(.system(size:10)).foregroundStyle(Color.nar) }
                                }.padding(.horizontal,10).padding(.vertical,5)
                                    .background(current ? Color.white.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:8))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(index)
                        }
                    }.padding(8)
                }.onAppear { if let current=model.navigator.current { proxy.scrollTo(current,anchor:.center) } }
                    .onChange(of:model.navigator.current) { current in if let current { withAnimation { proxy.scrollTo(current,anchor:.center) } } }
            }
        }
        .foregroundStyle(.white)
        .background(Color(white:0.09))
        .onHover { pointerInList=$0 }
        .onChange(of:model.search) { text in if !text.isEmpty { model.indexTags() } }
    }
    static func filterTitle(_ filter:PlayFilter)->String {
        switch filter { case .all:return "All";case .photos:return "Photos";case .audio:return "Audio";case .videos:return "Videos" }
    }
    func toggle(_ symbol:String,on:Bool,help:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:14,weight:.semibold)).frame(width:30,height:26)
                .foregroundStyle(on ? Color.nar:Color.white.opacity(0.75))
                .background(on ? Color.white.opacity(0.14):Color.clear,in:RoundedRectangle(cornerRadius:7))
        }.help(L10n.text(help)).accessibilityAddTraits(on ? .isSelected:[])
    }
    func clock(_ seconds:Double)->String { let s=Int(max(0,seconds));return s >= 3600 ? String(format:"%d:%02d:%02d",s/3600,s%3600/60,s%60):String(format:"%d:%02d",s/60,s%60) }
    /// The controls show on mouse movement and fade after a few quiet seconds while something plays.
    func showControls() {
        controlsShown=true;hideTask?.cancel()
        hideTask=Task { try? await Task.sleep(nanoseconds:2_800_000_000);guard !Task.isCancelled,model.playing,!listShown else { return };controlsShown=false }
    }
    func handle(_ key:PlayerKeys.Key)->Bool {
        showControls()
        switch key {
        case .next: model.next()
        case .previous: model.previous()
        case .play: model.togglePlay()
        case .forward: model.jump(forward:true)
        case .back: model.jump(forward:false)
        case .fullScreen: NSApp.keyWindow?.toggleFullScreen(nil)
        case .close:
            if let window=NSApp.keyWindow { if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { window.close() } }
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
    func makeNSView(context:Context)->NSImageView {
        let view=NSImageView();view.imageScaling = .scaleProportionallyUpOrDown;view.animates=true
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal);view.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        view.image=image;return view
    }
    func updateNSView(_ view:NSImageView,context:Context) { if view.image !== image { view.image=image } }
}

/// The player's keys and the mouse wheel. → or scroll down: next. ← or scroll up: previous.
/// Space: play or pause. ↑ ↓: jump forward or back. F: full screen. Esc: leave full screen or close.
struct PlayerKeys:NSViewRepresentable {
    enum Key { case next,previous,play,forward,back,fullScreen,close }
    let onKey:(Key)->Bool
    var onScroll:(Int)->Bool = { _ in false }
    final class KeyView:NSView {
        var onKey:((Key)->Bool)?
        var onScroll:((Int)->Bool)?
        private var monitors:[Any]=[]
        private var stepper=ScrollStepper(pointsPerStep:60,minimumInterval:0.25)
        override func hitTest(_ point:NSPoint)->NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            monitors.forEach(NSEvent.removeMonitor);monitors=[]
            guard window != nil else { return }
            if let keys=NSEvent.addLocalMonitorForEvents(matching:.keyDown,handler:{ [weak self] event in
                guard let self,let window=self.window,event.window === window,window.isKeyWindow,
                      event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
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
            if let wheel=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in
                guard let self,let window=self.window,event.window === window else { return event }
                let step=self.stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
                guard step != 0 else { return event }
                return self.onScroll?(step) == true ? nil:event
            }) { monitors.append(wheel) }
        }
        deinit { monitors.forEach(NSEvent.removeMonitor) }
    }
    func makeNSView(context:Context)->KeyView { let view=KeyView();view.onKey=onKey;view.onScroll=onScroll;return view }
    func updateNSView(_ view:KeyView,context:Context) { view.onKey=onKey;view.onScroll=onScroll }
}
