import AppKit
import NarCore

/// A self-test for the player: --player-smoke OUT FILE...
/// It walks the items with →, ← and checks that each opens in the right view and plays.
@MainActor enum PlayerProbe {
    static let active=CommandLine.arguments.contains("--player-smoke")
    static weak var model:PlayerModel?
    static func run(output:URL) async {
        var log:[String]=[]
        func sleep(_ s:Double) async { try? await Task.sleep(nanoseconds:UInt64(s*1_000_000_000)) }
        for _ in 0..<100 { if model != nil { break };await sleep(0.1) }
        guard let model else { try? Data("no player".utf8).write(to:output);NSApp.terminate(nil);return }
        // The test changes the owner's player settings; it puts them back at the end.
        let saved=(UserDefaults.standard.object(forKey:"playerVisual"),UserDefaults.standard.object(forKey:"playerFilter"),UserDefaults.standard.object(forKey:"playerShuffle"),UserDefaults.standard.object(forKey:"playerVolume"),UserDefaults.standard.object(forKey:"playerMuted"))
        func state() async -> String {
            for _ in 0..<150 { if !model.preparing,(model.image != nil || model.player != nil || model.failure != nil) { break };await sleep(0.1) }
            await sleep(1.2)
            let kind=model.item?.kind.rawValue ?? "none"
            let shown=model.image != nil ? "image":model.player != nil ? "player":"nothing"
            let moving=model.player.map { $0.rate != 0 && model.time>0.2 } ?? false
            return "\(model.counter) kind=\(kind) shown=\(shown) playing=\(moving) failure=\(model.failure ?? "-")"
        }
        log.append("start  "+(await state()))
        for _ in 0..<3 { model.next();log.append("→      "+(await state())) }
        model.previous();log.append("←      "+(await state()))
        model.shuffle=true;model.next();log.append("shuffle→ "+(await state()))
        model.previous();log.append("shuffle← "+(await state()))
        model.shuffle=false
        // ↑ ↑ ↓: the jump grows, then starts again at 5 s when the direction changes.
        let before=model.time
        model.jump(forward:true);let first=model.jumpNote ?? "-"
        model.jump(forward:true);let second=model.jumpNote ?? "-"
        model.jump(forward:false);let back=model.jumpNote ?? "-"
        await sleep(0.5)
        log.append("jumps  \(first) \(second) \(back) time \(Int(before))→\(Int(model.time))")
        // A click cycles the song views: picture, five waves, black, and back to the start.
        let start=model.visual;var seen:[Int]=[]
        for _ in 0..<PlayerModel.visuals { model.nextVisual();seen.append(model.visual);await sleep(0.2) }
        log.append("views  \(start) → \(seen.map(String.init).joined(separator:",")) peaks=\(model.peaks.count)")
        for filter in PlayFilter.allCases { model.filter=filter;log.append("filter \(filter.rawValue) "+(await state())) }
        model.filter = .all
        log.append("choices "+model.navigator.filters.map(\.rawValue).joined(separator:","))
        for query in ["tone","SAMPLE","clip mkv","nothing-like-this"] {
            model.search=query;log.append("search \(query) → \(model.listed.map { model.navigator.items[$0].url.lastPathComponent })")
        }
        model.search=""
        // Volume reaches the player; Add keeps the current item; removing the current item moves on.
        model.volume=0.4;model.muted=true
        log.append("volume \(model.player?.volume ?? -1) muted=\(model.player?.isMuted ?? false)")
        model.muted=false
        let playing=model.item?.url.lastPathComponent ?? "-",count=model.navigator.items.count
        if let first=model.navigator.items.first?.url { model.add([first]) }
        log.append("add same file → \(model.navigator.items.count-count) new")
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("nar-player-smoke",isDirectory:true)
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let copy=folder.appendingPathComponent("added copy.\(model.navigator.items[0].url.pathExtension)")
        try? FileManager.default.removeItem(at:copy);try? FileManager.default.copyItem(at:model.navigator.items[0].url,to:copy)
        model.add([copy])
        log.append("add new file → \(model.navigator.items.count) items, still \(model.item?.url.lastPathComponent ?? "-") (was \(playing))")
        if let current=model.navigator.current { model.remove([current]) }
        log.append("remove current → "+(await state()))
        for _ in 0..<50 { if model.info.count >= model.navigator.items.count { break };await sleep(0.1) }
        log.append("details "+model.details(0).replacingOccurrences(of:"\n",with:" | "))
        try? FileManager.default.removeItem(at:folder)
        // Zoom: the layer of the photo (and the video) really scales, panning stays inside the edges, and 0 resets.
        func views(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(views) }
        if let window=NSApp.windows.first(where:{ $0.isVisible && $0.title.contains("Player") }) {
            for kind in [PlayItem.Kind.photo,.video] {
                guard let index=model.navigator.items.firstIndex(where:{ $0.kind == kind }) else { continue }
                model.jump(to:index);_=await state()
                model.zoomStep(2);await sleep(0.5)
                let modelScale=model.zoom.scale
                let layerScale=views(window.contentView!).compactMap { view -> CGFloat? in
                    guard let layer=view.layer,view is AnimatedImageView.Container || view is VideoLayerView.LayerView else { return nil }
                    return layer.sublayerTransform.m11
                }.first ?? 0
                model.pan(by:CGSize(width:10_000,height:-10_000))
                let limit=(model.zoom.scale-1)*model.stageFrame.width/2
                let inside=abs(model.zoom.offset.width-limit)<0.5
                if kind == .photo,let view=window.contentView,let picture=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                    view.cacheDisplay(in:view.bounds,to:picture);try? picture.representation(using:.png,properties:[:])?.write(to:output.appendingPathExtension("zoom.png"))
                }
                model.resetZoom(animated:false);await sleep(0.3)
                log.append("zoom \(kind.rawValue) → model \(String(format:"%.2f",modelScale)) layer \(String(format:"%.2f",layerScale)) pan-limited=\(inside) reset=\(model.zoom.scale == 1 && model.zoom.offset == .zero)")
            }
        }
        // Minimized, the player keeps playing and Nar keeps its Dock icon.
        if let window=NSApp.windows.first(where:{ $0.isVisible && $0.title.contains("Player") }) {
            model.jump(to:model.navigator.items.firstIndex { $0.kind == .video } ?? 0)
            _=await state()
            // A picture of the window while the video plays, with the time row shown.
            if let view=window.contentView,let picture=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                view.cacheDisplay(in:view.bounds,to:picture);try? picture.representation(using:.png,properties:[:])?.write(to:output.appendingPathExtension("png"))
            }
            window.miniaturize(nil);await sleep(1.5)
            let moving=model.player.map { $0.rate != 0 } ?? false
            log.append("minimized → dock=\(NSApp.activationPolicy() == .regular ? "shown":"hidden") playing=\(moving)")
            window.deminiaturize(nil);await sleep(1)
        } else { log.append("minimized → no player window") }
        for (key,value) in [("playerVisual",saved.0),("playerFilter",saved.1),("playerShuffle",saved.2),("playerVolume",saved.3),("playerMuted",saved.4)] {
            if let value { UserDefaults.standard.set(value,forKey:key) } else { UserDefaults.standard.removeObject(forKey:key) }
        }
        try? Data(log.joined(separator:"\n").utf8).write(to:output)
        NSApp.terminate(nil)
    }
}
