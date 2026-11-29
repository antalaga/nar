import AppKit
import AVFoundation

/// A self-test for the video editors: --open-tool TOOL FILE --video-smoke OUT.json
/// It waits for the player, presses Space, and records whether the video plays.
/// Lets the self-test read the editor's playhead and press the same functions the buttons call.
@MainActor enum EditorProbe {
    static let active=CommandLine.arguments.contains("--video-smoke")
    static var playhead:()->Double={ 0 }
    static var actions:[String:()->Void]=[:]
    static var values:[String:()->String]=[:]
}

@MainActor enum VideoSmoke {
    static func layer(in view:NSView)->VideoLayerView.LayerView? {
        if let found=view as? VideoLayerView.LayerView { return found }
        for child in view.subviews { if let found=layer(in:child) { return found } }
        return nil
    }
    typealias Element=NSAccessibilityProtocol
    static func children(_ object:Element)->[Element] { (object.accessibilityChildren() ?? []).compactMap { $0 as? Element } }
    static func name(_ object:Element)->String? { object.accessibilityLabel() ?? object.accessibilityTitle() }
    static func element(in root:Element,label:String,depth:Int=0)->Element? {
        guard depth<40 else { return nil }
        for child in children(root) {
            if name(child) == label { return child }
            if let found=element(in:child,label:label,depth:depth+1) { return found }
        }
        return nil
    }
    static func labels(in root:Element,depth:Int=0)->[String] {
        guard depth<40 else { return [] }
        return children(root).flatMap { child in (name(child).map { [$0] } ?? []).filter { !$0.isEmpty }+labels(in:child,depth:depth+1) }
    }
    static func sleep(_ seconds:Double) async { try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000)) }
    static func run(output:URL) async {
        var log:[String:Any]=[:]
        var found:VideoLayerView.LayerView?
        for _ in 0..<200 {
            await sleep(0.1)
            if let window=NSApp.windows.first(where:{ $0 is ToolPanel && $0.isVisible }),let content=window.contentView,let view=layer(in:content),view.playerLayer.player?.currentItem?.status == .readyToPlay { found=view;break }
        }
        if let view=found,let player=view.playerLayer.player,let window=view.window {
            await sleep(1)
            window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
            await sleep(0.3)
            log["key"]=window.isKeyWindow;log["active"]=NSApp.isActive;log["readyForDisplay"]=view.playerLayer.isReadyForDisplay
            log["layerSize"]="\(Int(view.playerLayer.bounds.width))x\(Int(view.playerLayer.bounds.height))"
            let start=player.currentTime().seconds
            if let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:49) { NSApp.postEvent(event,atStart:false) }
            await sleep(1.5)
            log["rateAfterSpace"]=player.rate;log["advancedAfterSpace"]=player.currentTime().seconds-start
            player.pause();await sleep(0.3)
            let direct=player.currentTime().seconds;player.play();await sleep(1);log["advancedDirect"]=player.currentTime().seconds-direct;player.pause()
            await sleep(0.5)
            // Click a column of points over the play bar and record which ones start the video.
            if CommandLine.arguments.contains("--click-scan"),let content=window.contentView {
                var hits:[Int]=[]
                player.pause();await sleep(0.3)
                for x in stride(from:70,through:150,by:10) {
                    for y in stride(from:120,through:330,by:5) {
                        let point=NSPoint(x:CGFloat(x),y:CGFloat(y))
                        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                            if let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) { window.sendEvent(event) }
                        }
                        await sleep(0.12)
                        if player.rate != 0 { hits.append(x*1000+y);player.pause();await sleep(0.15) }
                    }
                }
                log["clickHits"]=hits.count;log["clickHitPoints"]=hits.map { "\($0/1000),\($0%1000)" }.joined(separator:" ")
                log["contentHeight"]=Int(content.bounds.height)
            }
            await sleep(0.3)
            log["playheadAfterPlaying"]=EditorProbe.playhead()
            EditorProbe.actions["play"]?();await sleep(1.2)
            log["playheadAfterPlayButton"]=EditorProbe.playhead();EditorProbe.actions["play"]?();await sleep(0.3)
            for name in ["split","frame"] { if let action=EditorProbe.actions[name] { action();await sleep(0.3) } }
            for (name,value) in EditorProbe.values { log[name]=value() }
            // The Play button, pressed the way a click or VoiceOver presses it.
            if let content=window.contentView,let play=element(in:content,label:"Play") {
                let before=player.currentTime().seconds
                log["playButtonPressed"]=play.accessibilityPerformPress()
                await sleep(1.2)
                log["advancedAfterButton"]=player.currentTime().seconds-before;player.pause()
            } else { log["playButton"]="not found" }
            if let content=window.contentView {
                for label in ["Split here","Add frame"] { if let button=element(in:content,label:label) { log[label]=button.isAccessibilityEnabled() ? "enabled":"disabled" } }
                log["labels"]=labels(in:content).prefix(60).joined(separator:" | ")
            }
        } else { log["error"]="No ready player in a tool window" }
        if let data=try? JSONSerialization.data(withJSONObject:log,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:output) }
        NSApp.terminate(nil)
    }
}
