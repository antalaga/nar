import SwiftUI
import AppKit
import AVFoundation
import ImageIO
import NarCore

/// Plays a mix of photos, videos and sound, one after another. → and ← move, Space plays or pauses.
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
    @Published var slideshow:Bool { didSet { UserDefaults.standard.set(slideshow,forKey:"playerSlideshow");scheduleSlide() } }
    @Published var seconds:Double { didSet { UserDefaults.standard.set(seconds,forKey:"playerSeconds");scheduleSlide() } }
    private var proxy:MediaPreviewResult?
    private var token=CancellationToken()
    private var slideTimer:Timer?
    private var endObserver:NSObjectProtocol?
    private var generation=UUID()

    init(items:[PlayItem]) {
        let defaults=UserDefaults.standard
        let filter=PlayFilter(rawValue:defaults.string(forKey:"playerFilter") ?? "") ?? .all
        navigator=PlayNavigator(items:items,filter:filter,shuffle:defaults.bool(forKey:"playerShuffle"),repeats:defaults.object(forKey:"playerRepeat") as? Bool ?? true)
        slideshow=defaults.bool(forKey:"playerSlideshow")
        seconds=defaults.object(forKey:"playerSeconds") as? Double ?? 5
    }
    var item:PlayItem? { navigator.item }
    var shuffle:Bool {
        get { navigator.shuffle }
        set { navigator.setShuffle(newValue);UserDefaults.standard.set(newValue,forKey:"playerShuffle") }
    }
    var repeats:Bool {
        get { navigator.repeats }
        set { navigator.repeats=newValue;UserDefaults.standard.set(newValue,forKey:"playerRepeat") }
    }
    var filter:PlayFilter {
        get { navigator.filter }
        set { let before=navigator.current;navigator.setFilter(newValue);UserDefaults.standard.set(newValue.rawValue,forKey:"playerFilter");if navigator.current != before { load() } }
    }
    var counter:String {
        let place=navigator.place
        let kind=item.map { ["photo":"Photo","video":"Video","audio":"Audio"][$0.kind.rawValue] ?? "" } ?? ""
        return "\(place.index) / \(place.count) · \(L10n.text(kind))"
    }

    func next() { if navigator.next() { load() } else { stopSlides() } }
    func previous() { if navigator.previous() { load() } }
    /// Space: play or pause a video or a song; for photos it starts or stops the slideshow.
    func togglePlay() {
        guard let item else { return }
        if item.kind == .photo { slideshow.toggle();return }
        guard let player else { return }
        if player.rate == 0 { if duration>0,time >= duration-0.05 { player.seek(to:.zero) };player.play() } else { player.pause() }
    }
    func seek(_ seconds:Double) { player?.seek(to:CMTime(seconds:seconds,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero);time=seconds }

    /// Shows the current item in the view that fits its kind.
    func load() {
        stop()
        guard let item else { return }
        let current=UUID();generation=current
        let cancel=CancellationToken();token=cancel
        title=item.url.deletingPathExtension().lastPathComponent;artist="";artwork=nil;failure=nil;time=0;duration=0
        switch item.kind {
        case .photo:
            let url=item.url
            Task {
                let picture=await Task.detached(priority:.userInitiated) { Self.picture(url) }.value
                guard generation == current else { return }
                image=picture
                if picture == nil { failure=L10n.text("This photo could not be opened.") }
                scheduleSlide()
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
                    if item.kind == .audio { await readTags(prepared.originalURL,current:current) }
                } catch {
                    guard generation == current,!cancel.isCancelled else { return }
                    preparing=false;failure=error.localizedDescription
                }
            }
        }
    }
    func stop() {
        token.cancel();stopSlides()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver);self.endObserver=nil }
        player?.pause();player?.replaceCurrentItem(with:nil);player=nil;playing=false;image=nil;preparing=false
        proxy?.removeTemporaryFiles();proxy=nil
    }
    private func stopSlides() { slideTimer?.invalidate();slideTimer=nil }
    private func scheduleSlide() {
        stopSlides()
        guard slideshow,item?.kind == .photo,image != nil else { return }
        slideTimer=Timer.scheduledTimer(withTimeInterval:seconds,repeats:false) { [weak self] _ in Task { @MainActor in self?.next() } }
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
    var body:some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
            if model.preparing { ProgressView().controlSize(.large).tint(.white) }
            if let failure=model.failure {
                VStack(spacing:8) { Image(systemName:"exclamationmark.triangle").font(.system(size:30));Text(verbatim:failure).font(.system(size:13)) }.foregroundStyle(.white.opacity(0.8))
            }
            VStack { Spacer();controls.opacity(controlsShown ? 1:0) }
        }
        .environment(\.colorScheme,.dark)
        .onContinuousHover { _ in showControls() }
        .background(PlayerKeys { key in handle(key) })
        .onAppear { model.load();showControls();if PlayerProbe.active { PlayerProbe.model=model } }
        .onDisappear { model.stop() }
        .onChange(of:model.item?.url) { _ in showControls() }
    }
    @ViewBuilder var content:some View {
        switch model.item?.kind {
        case .photo?:
            if let image=model.image {
                AnimatedImageView(image:image).padding(.bottom,controlsShown ? 0:0)
            }
        case .video?:
            if let player=model.player {
                VideoLayerView(player:player,onTime:{ model.time=$0 },onPlayback:{ model.playing=$0 }).id(ObjectIdentifier(player))
            }
        case .audio?:
            VStack(spacing:18) {
                ZStack {
                    RoundedRectangle(cornerRadius:20,style:.continuous).fill(Color.white.opacity(0.08))
                    if let artwork=model.artwork { Image(nsImage:artwork).resizable().scaledToFill() }
                    else { Image(systemName:"music.note").font(.system(size:80,weight:.light)).foregroundStyle(.white.opacity(0.5)) }
                }.frame(width:260,height:260).clipShape(RoundedRectangle(cornerRadius:20,style:.continuous)).shadow(radius:20)
                VStack(spacing:6) {
                    Text(verbatim:model.title).font(.system(size:20,weight:.semibold,design:.rounded)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                    if !model.artist.isEmpty { Text(verbatim:model.artist).font(.system(size:14)).foregroundStyle(.white.opacity(0.65)) }
                }.padding(.horizontal,40)
                if let player=model.player { VideoLayerView(player:player,onTime:{ model.time=$0 },onPlayback:{ model.playing=$0 }).frame(width:1,height:1).opacity(0).id(ObjectIdentifier(player)) }
            }.padding(.bottom,80)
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
                Picker("Show",selection:Binding(get:{ model.filter },set:{ model.filter=$0 })) {
                    LText("All").tag(PlayFilter.all);LText("Photos").tag(PlayFilter.photos);LText("Video & music").tag(PlayFilter.media)
                }.pickerStyle(.segmented).labelsHidden().frame(width:250)
                Spacer()
                Button { model.previous() } label:{ Image(systemName:"backward.fill").frame(width:28,height:24) }.help(L10n.text("Previous (←)"))
                Button { model.togglePlay() } label:{ Image(systemName:isRunning ? "pause.fill":"play.fill").font(.system(size:18)).frame(width:36,height:28) }.help(L10n.text("Play or pause (Space)"))
                Button { model.next() } label:{ Image(systemName:"forward.fill").frame(width:28,height:24) }.help(L10n.text("Next (→)"))
                Text(verbatim:model.counter).font(.system(size:12,weight:.medium).monospacedDigit()).frame(minWidth:110,alignment:.leading)
                Spacer()
                toggle("shuffle",on:model.shuffle,help:"Shuffle") { model.shuffle.toggle() }
                toggle("repeat",on:model.repeats,help:"Repeat") { model.repeats.toggle() }
                toggle("photo.on.rectangle.angled",on:model.slideshow,help:"Slideshow for photos") { model.slideshow.toggle() }
                if model.slideshow {
                    Picker("Seconds",selection:$model.seconds) { ForEach([3.0,5,10],id:\.self) { Text(verbatim:"\(Int($0)) s").tag($0) } }.labelsHidden().frame(width:70)
                }
                Button { NSApp.keyWindow?.toggleFullScreen(nil) } label:{ Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:24,height:24) }.help(L10n.text("Full screen (F)"))
            }.buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal,18).padding(.vertical,12)
        .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .padding(16)
        .animation(.easeOut(duration:0.2),value:controlsShown)
    }
    var isRunning:Bool { model.item?.kind == .photo ? model.slideshow:model.playing }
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
        hideTask=Task { try? await Task.sleep(nanoseconds:2_800_000_000);guard !Task.isCancelled,isRunning else { return };controlsShown=false }
    }
    func handle(_ key:PlayerKeys.Key)->Bool {
        showControls()
        switch key {
        case .next: model.next()
        case .previous: model.previous()
        case .play: model.togglePlay()
        case .fullScreen: NSApp.keyWindow?.toggleFullScreen(nil)
        case .close:
            if let window=NSApp.keyWindow { if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { window.close() } }
        }
        return true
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

/// The player's keys: → next, ← previous, Space play or pause, F full screen, Esc leave full screen or close.
struct PlayerKeys:NSViewRepresentable {
    enum Key { case next,previous,play,fullScreen,close }
    let onKey:(Key)->Bool
    final class KeyView:NSView {
        var onKey:((Key)->Bool)?
        private var monitor:Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor);self.monitor=nil }
            guard window != nil else { return }
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self,let window=self.window,event.window === window,window.isKeyWindow,
                      event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
                let key:Key?
                switch event.keyCode {
                case 124: key = .next
                case 123: key = .previous
                case 49: key = .play
                case 3: key = .fullScreen
                case 53: key = .close
                default: key=nil
                }
                guard let key,self.onKey?(key) == true else { return event }
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context:Context)->KeyView { let view=KeyView();view.onKey=onKey;return view }
    func updateNSView(_ view:KeyView,context:Context) { view.onKey=onKey }
}
