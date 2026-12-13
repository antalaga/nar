import AppKit
import NarCore

enum WheelMode:String,CaseIterable { case convert,tools,actions }
final class WheelPanel:NSPanel { override var canBecomeKey:Bool { true } }
enum WebWheelAction { case download,thumbnail,audio,pagePDF }
struct WheelItem {
    var title:String
    var symbol:String? = nil
    var operation:NarCore.Operation? = nil
    var action:FileAction? = nil
    var webAction:WebWheelAction? = nil
    var windowPlacement:WindowPlacement? = nil
    var textAction:TextAction? = nil
}

/// The one look for every Nar wheel (files, web media, windows): a round glass panel above
/// other windows, with the wheel size and theme from Settings, that fades in at the pointer.
@MainActor enum WheelPanelStyle {
    static var size:CGFloat { CGFloat(320*UserDefaults.standard.double(forKey:"wheelScale")) }
    static var frame:NSRect { NSRect(x:0,y:0,width:size,height:size) }
    /// Sets up a new borderless panel and returns the wheel inside it.
    static func build(_ panel:NSPanel)->WheelView {
        panel.backgroundColor = .clear;panel.isOpaque=false;panel.hasShadow=false;panel.level = .statusBar
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary];panel.hidesOnDeactivate=false
        let size=panel.frame.width
        let effect=NSVisualEffectView(frame:NSRect(x:0,y:0,width:size,height:size));effect.material = .popover;effect.blendingMode = .behindWindow;effect.state = .active;effect.wantsLayer=true;effect.layer?.cornerRadius=size/2;effect.layer?.masksToBounds=true
        let view=WheelView(frame:effect.bounds);view.autoresizingMask=[.width,.height];effect.addSubview(view);panel.contentView=effect
        return view
    }
    /// For a hidden panel: takes the current wheel size and centers the panel on the point, inside its screen.
    static func place(_ panel:NSPanel,at point:NSPoint) {
        let size=Self.size
        if abs(panel.frame.width-size)>0.5 { panel.setContentSize(NSSize(width:size,height:size));panel.contentView?.layer?.cornerRadius=size/2 }
        let screen=NSScreen.screens.first(where:{$0.frame.contains(point)}) ?? NSScreen.main
        let visible=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let x=min(max(visible.minX+4,point.x-panel.frame.width/2),visible.maxX-panel.frame.width-4)
        let y=min(max(visible.minY+4,point.y-panel.frame.height/2),visible.maxY-panel.frame.height-4)
        panel.setFrameOrigin(NSPoint(x:x,y:y))
    }
    /// Applies the theme and brings the panel to the front; a panel that was hidden fades in.
    static func reveal(_ panel:NSPanel,fadeIn:Bool) {
        if let effect=panel.contentView as? NSVisualEffectView { effect.state=UserDefaults.standard.string(forKey:"conversionFanTheme")=="metallic" ? .inactive:.active }
        if fadeIn,NarMotion.enabled {
            panel.alphaValue=0;panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in context.duration=0.13;panel.animator().alphaValue=1 }
        } else { panel.alphaValue=1;panel.orderFrontRegardless() }
    }
}

@MainActor final class WheelController {
    let state:AppState
    var panel:NSPanel?
    var wheel:WheelView?
    var mode:WheelMode = .convert
    var inputs:[URL]=[]
    /// Selected text being dragged. While it is set, the wheel shows the text actions.
    var text:String?
    /// One text drag. The drop and the end of the drag can arrive in either order; the action runs once.
    private var textSession=0
    private var textApplied=false
    var keyMonitor:Any?
    private var keyboardMode=false
    private var focusObserver:NSObjectProtocol?
    private var keyWindowObserver:NSObjectProtocol?
    init(state:AppState) {
        self.state=state
        focusObserver=NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:NSApp,queue:.main) { [weak self] _ in Task { @MainActor in if self?.keyboardMode == true { self?.hide() } } }
    }
    func show(inputs:[URL],mode:WheelMode,at point:NSPoint,keyboard:Bool=false) {
        guard !inputs.isEmpty,!state.working else { return }
        WheelFeedback.shared.prepare()
        self.inputs=inputs;self.mode=mode;keyboardMode=keyboard;text=nil
        var items:[WheelItem]=[]
        if inputs.first?.isFileURL == false {
            let media=WebMediaDragPayload.parse(urls:inputs.map(\.absoluteString))
            let video=media?.videoURL != nil
            let photos=media?.isInstagramPhotoPost == true
            items=[WheelItem(title:photos ? "Download photos…":video ? "Download video…":media?.imageURL != nil ? "Download image…":"Download…",symbol:photos ? "photo.on.rectangle":video ? "play.rectangle":"arrow.down.circle",webAction:.download)]
            if video,media?.imageURL != nil { items.append(WheelItem(title:"Download thumbnail…",symbol:"photo",webAction:.thumbnail)) }
            if !photos,(video || media?.imageURL == nil) { items.append(WheelItem(title:"Audio MP3…",symbol:"waveform",webAction:.audio)) }
            items.append(WheelItem(title:"Page as PDF",symbol:"doc.richtext",webAction:.pagePDF))
        } else { switch mode {
        case .convert: items=FeatureCatalog.formats(for:inputs).map{WheelItem(title:$0 == "gz" ? "GZIP":$0.uppercased(),operation:.convert($0))}
        // Every file and folder has Metadata. Where Nar cannot edit it, the item shows size, kind and dates.
        case .tools:
            let tools=WheelMenus.tools(for:inputs)
            items=tools.map{WheelItem(title:FeatureCatalog.toolNames[$0] ?? $0.title,symbol:FeatureCatalog.toolSymbols[$0],operation:.tool($0))}
            if !tools.contains(.removeMetadata) { items.append(WheelItem(title:FileAction.info.title,symbol:FileAction.info.symbol,action:.info)) }
        // Open plays photos, videos and songs in Narplayer. It shows only when Narplayer is installed.
        // Chat About This shows only when an AI service is connected and in use.
        case .actions: items=FileAction.allCases.filter { action in
            switch action {
            case .open:return Narplayer.isInstalled && MediaPlaylist.containsMedia(inputs)
            case .chat:return AIConnectionStore.shared.hasActiveService
            case .info:return FolderInfoSize.containsFolder(inputs)
            default:return true
            }
        }.map{WheelItem(title:$0.title,symbol:$0.symbol,action:$0)}
        } }
        _=present(items:items,centerTitle:inputs.first?.isFileURL == false ? "Web media":nil,at:point,keyboard:keyboard)
        if keyMonitor == nil {
            keyMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.flagsChanged]) { [weak self] event in
                guard let self,self.panel?.isVisible == true else { return event }
                if self.text == nil,self.inputs.first?.isFileURL != false,event.type == .flagsChanged,let next=DragMonitor.mode(for:event.modifierFlags),next != self.mode { self.show(inputs:self.inputs,mode:next,at:NSEvent.mouseLocation,keyboard:keyboard);return nil }
                if self.text == nil,self.inputs.first?.isFileURL != false,event.type == .keyDown,let next=DragMonitor.mode(for:event.modifierFlags),next != self.mode { self.show(inputs:self.inputs,mode:next,at:NSEvent.mouseLocation,keyboard:keyboard);return nil }
                if event.type == .keyDown { self.wheel?.keyDown(with:event);return nil };return event
            }
        }
    }
    /// The text actions for dragged text: Translate, Explain Simpler, Correct and Summarize.
    func showText(_ text:String,at point:NSPoint) {
        guard !text.isEmpty,!state.working,AIConnectionStore.shared.hasActiveService else { return }
        WheelFeedback.shared.prepare()
        inputs=[];mode = .actions;keyboardMode=false;self.text=text;textSession += 1;textApplied=false
        _=present(items:TextAction.allCases.map { WheelItem(title:$0.title,symbol:$0.symbol,textAction:$0) },centerTitle:"Text",at:point,keyboard:false)
    }
    /// Shows the items in the wheel panel and returns true when the panel was already on screen.
    private func present(items:[WheelItem],centerTitle:String?,at point:NSPoint,keyboard:Bool)->Bool {
        let exists=panel?.isVisible ?? false
        if panel == nil {
            let p=WheelPanel(contentRect:WheelPanelStyle.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            let view=WheelPanelStyle.build(p)
            view.onSelect = { [weak self] item in self?.apply(item) };view.onCancel = { [weak self] in self?.hide() }
            view.onDragInputs = { [weak self] urls in guard let self else { return };self.show(inputs:urls,mode:self.mode,at:NSEvent.mouseLocation,keyboard:self.keyboardMode) }
            self.panel=p;self.wheel=view
            keyWindowObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:p,queue:.main) { [weak self] _ in Task { @MainActor in if self?.keyboardMode == true { self?.hide() } } }
        }
        wheel?.centerTitle=centerTitle;wheel?.items=items;wheel?.inputs=inputs;wheel?.text=text;wheel?.mode=mode;wheel?.selected=keyboard ? (items.isEmpty ? nil:0):nil
        if let p=panel {
            if !exists { WheelPanelStyle.place(p,at:point) }
            WheelPanelStyle.reveal(p,fadeIn:!exists)
        }
        wheel?.needsDisplay=true;wheel?.updateAccessibility()
        if keyboard { panel?.makeKey();panel?.makeFirstResponder(wheel) }
        return exists
    }
    func apply(_ item:WheelItem) {
        let text=self.text
        hide()
        if let action=item.textAction { runText(action,text);return }
        if let action=item.webAction,let media=WebMediaDragPayload.parse(urls:inputs.map(\.absoluteString)) {
            switch action {
            case .download:state.onWebDownload?(media.primaryURL,media.isInstagramPhotoPost || (media.videoURL == nil && media.imageURL != nil) ? .original:.video)
            case .thumbnail:if let image=media.imageURL { state.onWebDownload?(image,.original) }
            case .audio:state.onWebDownload?(media.videoURL ?? media.primaryURL,.audioMP3)
            case .pagePDF:state.savePageAsPDF(inputs.first ?? media.primaryURL)
            };return
        }
        // A job may have started while the wheel was open; keep its selection.
        guard !state.working else { return }
        state.inputs=inputs;if let action=item.action { state.perform(action) };if let op=item.operation { state.select(op) }
    }
    private func runText(_ action:TextAction,_ text:String?) {
        guard let text,!textApplied else { return }
        textApplied=true;state.onTextAction?(action,text)
    }
    // The text stays after hide(): a drop that arrives just after the drag ended still needs it.
    func hide() { keyboardMode=false;panel?.orderOut(nil);if let monitor=keyMonitor { NSEvent.removeMonitor(monitor);keyMonitor=nil } }
    func endDrag() {
        guard !keyboardMode else { return }
        // Text drags: the drag watcher can see the mouse go up before the drop reaches the wheel.
        // If the pointer was on an action, run it unless the drop does so first.
        if let text,!textApplied,let wheel,let index=wheel.selected,wheel.items.indices.contains(index),let action=wheel.items[index].textAction {
            let session=textSession
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
                guard let self,self.textSession == session else { return }
                self.runText(action,text)
            }
        }
        hide()
    }
    deinit { if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) };if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) } }
}

final class WheelView:NSView {
    var items:[WheelItem]=[] { didSet { labelLayouts.removeAll() } }
    private var labelLayouts:[Int:WheelLabelLayout.Content]=[:]
    private var labelBounds=NSRect.zero
    var inputs:[URL]=[]
    var mode:WheelMode = .convert
    var centerTitle:String?
    var selected:Int? {
        didSet {
            guard oldValue != selected else { return }
            needsDisplay=true
            if selected != nil { WheelFeedback.shared.selectionChanged() }
        }
    }
    var onSelect:((WheelItem)->Void)?
    var onCancel:(()->Void)?
    var onDragInputs:(([URL])->Void)?
    /// Set while the wheel shows the text actions for dragged text.
    var text:String?
    private var tracking:NSTrackingArea?
    override var acceptsFirstResponder:Bool { true }
    override init(frame:NSRect) { super.init(frame:frame);registerForDraggedTypes(WebLinkPayload.pasteboardTypes);setAccessibilityRole(.group);setAccessibilityLabel("Nar \(mode.rawValue) wheel") }
    required init?(coder:NSCoder) { fatalError() }
    override func updateTrackingAreas() { if let tracking { removeTrackingArea(tracking) };tracking=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],owner:self);addTrackingArea(tracking!);super.updateTrackingAreas() }
    var geometry:WheelGeometry { WheelGeometry(bounds:bounds,count:items.count) }
    var center:NSPoint { geometry.center }
    var radius:CGFloat { geometry.radius }
    var inner:CGFloat { geometry.inner }
    func petal(_ index:Int)->NSBezierPath { geometry.petal(index) }
    override func draw(_ dirtyRect:NSRect) {
        if labelBounds != bounds { labelLayouts.removeAll();labelBounds=bounds }
        let solid=UserDefaults.standard.string(forKey:"conversionFanTheme")=="metallic"

        let backdrop=NSBezierPath(ovalIn:bounds.insetBy(dx:bounds.width*0.035,dy:bounds.height*0.035));NSColor.windowBackgroundColor.withAlphaComponent(0.22).setFill();backdrop.fill()
        NSColor.gray.withAlphaComponent(0.17).setStroke();backdrop.lineWidth=0.7;backdrop.stroke()
        for (i,item) in items.enumerated() {
            let path=petal(i)
            if solid,selected != i,let gradient=NSGradient(starting:WheelColor.tint.start,ending:WheelColor.tint.end) { gradient.draw(in:path,angle:90) }
            else if selected==i,let gradient=NSGradient(starting:WheelColor.highlight.start,ending:WheelColor.highlight.end) { gradient.draw(in:path,angle:80) }
            else { NSColor.controlBackgroundColor.withAlphaComponent(0.88).setFill();path.fill() }
            NSColor.gray.withAlphaComponent(0.24).setStroke();path.lineWidth=0.7;path.stroke()
            let foreground=selected==i || solid ? WheelColor.ink:NSColor.labelColor
            let scale=min(bounds.width,bounds.height)/320
            let source=item.symbol.flatMap { NSImage(systemSymbolName:$0,accessibilityDescription:item.title) }
            let baseFont=NSFont.systemFont(ofSize:(source == nil ? 13:9.5)*scale,weight:.semibold)
            let font=baseFont.fontDescriptor.withDesign(.rounded).flatMap{NSFont(descriptor:$0,size:baseFont.pointSize)} ?? baseFont
            let layout:WheelLabelLayout.Content
            if let cached=labelLayouts[i] { layout=cached }
            else {
                layout=WheelLabelLayout.fitted(L10n.uppercase(item.title),font:font,color:.labelColor,
                                               inside:path,centers:geometry.labelCenters(i),
                                               maximumWidth:84*scale,iconSize:source == nil ? nil:20*scale,scale:scale)
                labelLayouts[i]=layout
            }
            if let placement=item.windowPlacement,let slot=layout.iconRect {
                WindowPlacementGlyph.draw(placement,in:slot,color:foreground)
            } else if let source,let slot=layout.iconRect {
                let image=source.withSymbolConfiguration(.init(paletteColors:[foreground])) ?? source
                image.isTemplate=false
                let fit=min(slot.width/max(1,image.size.width),slot.height/max(1,image.size.height))
                let size=NSSize(width:image.size.width*fit,height:image.size.height*fit)
                let rect=NSRect(x:slot.midX-size.width/2,y:slot.midY-size.height/2,width:size.width,height:size.height)
                image.draw(in:rect)
            }
            WheelLabelLayout.draw(layout,color:foreground)
        }
        let disc=geometry.disc;NSColor.controlBackgroundColor.setFill();disc.fill()
        func key(_ setting:String,_ fallback:String)->String { let name=UserDefaults.standard.string(forKey:setting) ?? fallback;return ModifierChord.legacy(name)?.symbols ?? name }
        let emptyTitle=mode == .tools ? "No file tools\n\(key("convertKey","shift")) Convert\n\(key("actionsKey","control")) Actions":"No formats\n\(key("toolsKey","command")) Tools\n\(key("actionsKey","control")) Actions"
        let title=selected.flatMap{items.indices.contains($0) ? items[$0].title:nil} ?? (items.isEmpty ? emptyTitle:(centerTitle ?? mode.rawValue.capitalized))
        let layout=WheelLabelLayout.fitted(L10n.text(title),font:NSFont.systemFont(ofSize:(items.isEmpty ? 10:11)*geometry.scale,weight:.semibold),
                                           color:.labelColor,inside:disc,centers:[center],
                                           maximumWidth:inner*2-16*geometry.scale,scale:geometry.scale)
        WheelLabelLayout.draw(layout)
    }
    /// Uses the same rendered label geometry; never substitutes a test-only layout.
    func labelAuditIssues(_ index:Int,title:String)->[String] {
        guard let layout=labelLayouts[index] else { return ["Wheel label did not render: "+title] }
        var issues:[String]=[]
        if !WheelLabelLayout.fits(layout,inside:petal(index),padding:3.5*geometry.scale) {issues.append("Wheel label is clipped: "+title)}
        for line in layout.lines where abs(line.ink.midX-layout.textRect.midX)>0.5*geometry.scale {issues.append("Wheel line is not centered: "+line.text)}
        return issues
    }
    func updateSelection(_ point:NSPoint) { selected=items.indices.first{petal($0).contains(point)} }
    func updateAccessibility() {
        setAccessibilityLabel(L10n.text(inputs.first?.isFileURL == false ? "Nar web media wheel":"Nar \(mode.rawValue) wheel"))
        let children=items.enumerated().map { index,item -> WheelAccessibilityItem in
            let child=WheelAccessibilityItem();child.setAccessibilityRole(.button);child.setAccessibilityEnabled(true);child.setAccessibilityLabel(L10n.text(item.operation?.title ?? item.title));child.setAccessibilityParent(self)
            if let window { child.setAccessibilityFrame(window.convertToScreen(convert(petal(index).bounds,to:nil))) }
            // An assistive app can still hold a petal of a closed or redrawn wheel; only the shown wheel's own petals act.
            child.activate = { [weak self,weak child] in guard let self,let child,self.window?.isVisible == true,self.accessibilityChildren()?.contains(where:{($0 as AnyObject) === child}) == true else { return false };self.onSelect?(item);return true };return child
        }
        setAccessibilityChildren(children)
    }
    override func mouseMoved(with event:NSEvent) { updateSelection(convert(event.locationInWindow,from:nil)) }
    override func mouseExited(with event:NSEvent) { selected=nil }
    override func mouseDown(with event:NSEvent) { updateSelection(convert(event.locationInWindow,from:nil));if let selected { onSelect?(items[selected]) } else { onCancel?() } }
    override func keyDown(with event:NSEvent) {
        switch event.keyCode {
        case 53,48: onCancel?()
        case 123,126: if !items.isEmpty { selected=((selected ?? 0)-1+items.count)%items.count }
        case 124,125: if !items.isEmpty { selected=((selected ?? -1)+1)%items.count }
        case 115: selected=items.isEmpty ? nil:0
        case 119: selected=items.isEmpty ? nil:items.count-1
        // A held key is one press: its auto-repeat must not pick the petal the keyboard wheel preselects.
        case 36,49: if !event.isARepeat,let selected { onSelect?(items[selected]) }
        default: break
        }
    }
    /// During a drag, DragMonitor takes the scroll first to change the menu; any other scroll closes the wheel.
    override func scrollWheel(with event:NSEvent) { onCancel?() }
    private func incoming(_ sender:NSDraggingInfo)->Bool {
        if text != nil {
            guard sender.draggingPasteboard.string(forType:.string) != nil else { return false }
            updateSelection(convert(sender.draggingLocation,from:nil));return true
        }
        let urls=WebLinkPayload.urls(from:sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        // Many dragged files cover the petals. Over the wheel, macOS gathers them into one small stack at the
        // pointer (as over the Dock); they spread out again when the drag leaves the wheel.
        if sender.draggingFormation != .stack { sender.draggingFormation = .stack }
        if urls != inputs { onDragInputs?(urls) }
        // show() refuses new inputs while a job runs; the petals still belong to the old ones.
        guard urls == inputs else { selected=nil;return false }
        updateSelection(convert(sender.draggingLocation,from:nil));return true
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation { incoming(sender) ? .copy:[] }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation { incoming(sender) ? .copy:[] }
    override func draggingExited(_ sender:NSDraggingInfo?) { selected=nil }
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool { selected != nil }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool { guard incoming(sender),let selected,items.indices.contains(selected) else { onCancel?();return false };onSelect?(items[selected]);return true }
    override func concludeDragOperation(_ sender:NSDraggingInfo?) { onCancel?() }
}
final class WheelAccessibilityItem:NSAccessibilityElement {
    var activate:(()->Bool)?
    override func accessibilityPerformPress()->Bool { activate?() ?? false }
}

@MainActor final class DragMonitor {
    private var timer:Timer?
    private var shown=false
    private var lastMode:WheelMode?
    private var downOrigin=NSPoint.zero
    private var session=DragPasteboardSession()
    private var traceState=""
    /// The menu for this drag. A modifier key sets it when pressed; scrolling moves it to the next
    /// or previous menu. Releasing a key keeps it, so the wheel does not close under the pointer.
    private var chosenMode:WheelMode?
    private var lastFlagMode:WheelMode?
    /// The dragged items once a drag is under way (moved and fresh), so scrolling can open the wheel.
    private var dragURLs:[URL]?
    /// Selected text being dragged, when text actions are available. A wheel key or a scroll opens its wheel.
    private var dragText:String?
    private var textWanted=false
    private var stepper=ScrollStepper()
    /// The sign of the first scroll step of this drag.
    private var forward=0
    private var scrollMonitors:[Any]=[]
    let onActivate:([URL],WheelMode,NSPoint)->Void
    let onEnd:()->Void
    /// Called when selected text is dragged with a wheel key held and an AI service is in use.
    var onText:((String,NSPoint)->Void)?
    init(onEnd:@escaping()->Void,onActivate:@escaping([URL],WheelMode,NSPoint)->Void) {
        self.onEnd=onEnd
        self.onActivate=onActivate
        timer=Timer(timeInterval:0.025,repeats:true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(timer!,forMode:.common)
        // Over Finder the global monitor sees the scroll; over Nar's own wheel the local one does,
        // and swallows it so the wheel does not treat it as a cancel. Neither needs a permission.
        if let global=NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in MainActor.assumeIsolated { _=self?.scrolled(event) } }) { scrollMonitors.append(global) }
        if let local=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in
            let used=MainActor.assumeIsolated { self?.scrolled(event) == true }
            return used ? nil:event
        }) { scrollMonitors.append(local) }
    }
    /// Scrolling during a drag opens the wheel, then moves through the menus as a cycle.
    /// Returns true when the scroll was used.
    private func scrolled(_ event:NSEvent)->Bool {
        guard UserDefaults.standard.bool(forKey:"enabled") else { return false }
        // Text has one menu: the first scroll step opens it, as for files and web media.
        if dragText != nil {
            let step=stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
            if step != 0,!shown { textWanted=true;tick() }
            return true
        }
        guard let urls=dragURLs else { return false }
        let step=stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
        guard step != 0 else { return true }
        if urls.first?.isFileURL == false { chosenMode = .tools }
        else if let current=chosenMode ?? (shown ? lastMode:nil) {
            // The first direction is forward: keep scrolling that way for the next menu, the other way to go back.
            if forward == 0 { forward=step }
            chosenMode=Self.mode(after:current,step:(step>0) == (forward>0) ? 1:-1,for:urls)
        }
        // The first step, up or down, opens the first menu in the order chosen in Settings.
        else { forward=step;let order=WheelMenus.order;chosenMode=Self.mode(after:order[order.count-1],step:1,for:urls) }
        tick();return true
    }
    /// The next menu in the order chosen in Settings. Menus with nothing to offer are skipped.
    static func mode(after current:WheelMode,step:Int,for urls:[URL])->WheelMode {
        let all=WheelMenus.order
        var index=all.firstIndex(of:current) ?? 0
        for _ in all {
            index=(index+step+all.count)%all.count
            let mode=all[index]
            switch mode {
            case .convert: if !FeatureCatalog.formats(for:urls).isEmpty { return mode }
            case .tools,.actions: return mode
            }
        }
        return current
    }
    static func mode(for flags:NSEvent.ModifierFlags)->WheelMode? {
        switch ModifierPreferences.wheel(for:flags) {
        case .conversions:return .convert
        case .tools:return .tools
        case .actions:return .actions
        case nil:return nil
        }
    }
    private func tick() {
        let down=NSEvent.pressedMouseButtons & 1 != 0 || CGEventSource.buttonState(.combinedSessionState,button:.left)
        let globalFlags=NSEvent.ModifierFlags(rawValue:UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        let flags=NSEvent.modifierFlags.union(globalFlags).intersection([.shift,.command,.control,.option])
        let board=NSPasteboard(name:.drag)
        let fresh=session.containsFreshDrag(isDown:down,changeCount:board.changeCount,now:ProcessInfo.processInfo.systemUptime)
        #if DEBUG
        let trace="drag down=\(down) flags=\(flags.rawValue) pasteboard=\(board.changeCount) shown=\(shown)"
        if trace != traceState {
            traceState=trace;NSLog("Nar %@",trace)
            let url=FileManager.default.temporaryDirectory.appendingPathComponent("nar-drag-\(ProcessInfo.processInfo.processIdentifier).log")
            if !FileManager.default.fileExists(atPath:url.path) { FileManager.default.createFile(atPath:url.path,contents:nil,attributes:[.posixPermissions:0o600]) }
            if let handle=try? FileHandle(forWritingTo:url) { _ = try? handle.seekToEnd();try? handle.write(contentsOf:Data((trace+"\n").utf8));try? handle.close() }
        }
        #endif
        guard down,UserDefaults.standard.bool(forKey:"enabled") else {
            if shown { onEnd() }
            shown=false;lastMode=nil;downOrigin=NSEvent.mouseLocation
            chosenMode=nil;lastFlagMode=nil;dragURLs=nil;dragText=nil;textWanted=false;forward=0;stepper.reset();return
        }
        let point=NSEvent.mouseLocation
        guard hypot(point.x-downOrigin.x,point.y-downOrigin.y)>4,fresh else { return }
        // Selected text opens the text actions, when an AI service is in use: with a wheel key held,
        // or with a scroll, the same two ways as files.
        if onText != nil,AIConnectionStore.shared.hasActiveService,let text=WebLinkPayload.selectedText(from:board) {
            dragText=text
            guard !shown,Self.mode(for:flags) != nil || textWanted else { return }
            shown=true;lastMode = .actions;onText?(text,point);return
        }
        let urls=WebLinkPayload.urls(from:board)
        guard !urls.isEmpty else { return }
        dragURLs=urls
        let flagMode=Self.mode(for:flags)
        if flagMode != lastFlagMode { lastFlagMode=flagMode;if let flagMode { chosenMode=flagMode } }
        guard let mode=chosenMode,!shown || mode != lastMode else { return }
        if urls.first?.isFileURL != false || mode == .tools {
            shown=true;lastMode=mode;onActivate(urls,mode,NSEvent.mouseLocation)
        }
    }
}
