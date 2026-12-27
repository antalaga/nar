import AppKit
import NarCore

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
/// other windows, with the wheel size from Settings, that fades in at the pointer.
@MainActor enum WheelPanelStyle {
    /// The side of the panel: for the file wheel, or for one ring with this many tiles. Tiles have the same scale in both.
    static func size(ring count:Int?)->CGFloat { (count.map(WheelGeometry.singleSize) ?? WheelGeometry.layeredSize)*CGFloat(UserDefaults.standard.double(forKey:"wheelScale")) }
    static var frame:NSRect { let size=size(ring:nil);return NSRect(x:0,y:0,width:size,height:size) }
    /// Sets up a new borderless panel and returns the wheel inside it.
    static func build(_ panel:NSPanel)->WheelView {
        panel.backgroundColor = .clear;panel.isOpaque=false;panel.hasShadow=true;panel.level = .statusBar
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary];panel.hidesOnDeactivate=false
        let size=panel.frame.width
        let effect=NSVisualEffectView(frame:NSRect(x:0,y:0,width:size,height:size));effect.material = .popover;effect.blendingMode = .behindWindow;effect.state = .active;effect.wantsLayer=true;effect.layer?.cornerRadius=size/2;effect.layer?.masksToBounds=true
        let view=WheelView(frame:effect.bounds);view.autoresizingMask=[.width,.height];effect.addSubview(view);panel.contentView=effect
        return view
    }
    /// For a hidden panel: takes the current wheel size and centers the panel on the point, inside its screen.
    static func place(_ panel:NSPanel,at point:NSPoint,ring count:Int?=nil) {
        let size=size(ring:count)
        if abs(panel.frame.width-size)>0.5 { panel.setContentSize(NSSize(width:size,height:size)) }
        panel.contentView?.layer?.cornerRadius=size/2
        let screen=NSScreen.screens.first(where:{$0.frame.contains(point)}) ?? NSScreen.main
        let visible=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let x=min(max(visible.minX+4,point.x-panel.frame.width/2),visible.maxX-panel.frame.width-4)
        let y=min(max(visible.minY+4,point.y-panel.frame.height/2),visible.maxY-panel.frame.height-4)
        panel.setFrameOrigin(NSPoint(x:x,y:y))
    }
    /// Brings the panel to the front; a panel that was hidden fades in.
    static func reveal(_ panel:NSPanel,fadeIn:Bool) {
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
    var inputs:[URL]=[]
    /// Selected text being dragged. While it is set, the wheel shows the text actions.
    var text:String?
    /// One text drag. The drop and the end of the drag can arrive in either order; the action runs once.
    private var textSession=0
    private var textApplied=false
    private var keyMonitor:Any?
    private var clickMonitor:Any?
    private var keyboardMode=false
    private var focusObserver:NSObjectProtocol?
    private var keyWindowObserver:NSObjectProtocol?
    init(state:AppState) {
        self.state=state
        focusObserver=NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:NSApp,queue:.main) { [weak self] _ in Task { @MainActor in if self?.keyboardMode == true { self?.hide() } } }
    }
    /// Files get the wheel with two layers; `group` opens one group at once. Web links get one layer.
    func show(inputs:[URL],group:WheelGroup?,at point:NSPoint,keyboard:Bool=false) {
        guard !inputs.isEmpty else { return }
        WheelFeedback.shared.prepare()
        if !keyboard { unpin() }
        self.inputs=inputs;keyboardMode=keyboard;text=nil
        if inputs.first?.isFileURL == false {
            present(items:WheelMenus.web(inputs),at:point,keyboard:keyboard)
        } else {
            let menus=WheelMenus.menus(for:inputs)
            // The keyboard needs a group with something in it. A drag can start with every group closed.
            let filled=menus.filter { !$0.items.isEmpty }.map(\.group)
            let open=group.flatMap { filled.contains($0) ? $0:nil } ?? (keyboard ? filled.first:nil)
            present(menus:menus,open:open,at:point,keyboard:keyboard)
        }
        watchKeys()
    }
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self,self.panel?.isVisible == true else { return event }
            self.wheel?.keyDown(with:event);return nil
        }
    }
    private func unpin() {
        keyboardMode=false;wheel?.pinned=false
        if let monitor=clickMonitor { NSEvent.removeMonitor(monitor);clickMonitor=nil }
    }
    /// The wheel is open and the point is on it.
    func covers(_ point:NSPoint)->Bool {
        guard let panel,panel.isVisible,let wheel else { return false }
        return wheel.outline.contains(wheel.convert(panel.convertPoint(fromScreen:point),from:nil))
    }
    /// Files were dropped on a group: the wheel stays, so an item can be clicked.
    private func pin() {
        guard !keyboardMode,let panel,let wheel else { return }
        keyboardMode=true;wheel.pinned=true
        panel.makeKey();panel.makeFirstResponder(wheel)
        // A click in another app closes it.
        clickMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.hide() } }
    }
    /// The text actions for dragged text: Translate, Explain Simpler, Correct and Summarize.
    func showText(_ text:String,at point:NSPoint) {
        guard !text.isEmpty,AIConnectionStore.shared.hasActiveService else { return }
        WheelFeedback.shared.prepare()
        unpin();inputs=[];self.text=text;textSession += 1;textApplied=false
        present(items:TextAction.allCases.map { WheelItem(title:$0.title,symbol:$0.symbol,textAction:$0) },at:point,keyboard:false)
    }
    /// Shows the wheel: `menus` for the two layers, or `items` for one layer.
    private func present(menus:[WheelMenu]=[],open:WheelGroup?=nil,items:[WheelItem]=[],at point:NSPoint,keyboard:Bool) {
        // A wheel that the pointer left opens again at the pointer.
        let exists=keyboard ? panel?.isVisible ?? false:covers(point)
        if panel == nil {
            let p=WheelPanel(contentRect:WheelPanelStyle.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            let view=WheelPanelStyle.build(p)
            view.onSelect = { [weak self] item in self?.apply(item) };view.onCancel = { [weak self] in self?.hide() }
            view.onPin = { [weak self] in self?.pin() }
            view.onDragInputs = { [weak self] urls in guard let self else { return };self.show(inputs:urls,group:self.wheel?.open,at:NSEvent.mouseLocation,keyboard:self.keyboardMode) }
            self.panel=p;self.wheel=view
            keyWindowObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:p,queue:.main) { [weak self] _ in Task { @MainActor in if let self,self.keyboardMode,self.panel?.isKeyWindow != true { self.hide() } } }
        }
        guard let panel,let wheel else { return }
        let layered = !menus.isEmpty
        let ring=layered ? nil:items.count
        if !exists || abs(panel.frame.width-WheelPanelStyle.size(ring:ring))>0.5 { WheelPanelStyle.place(panel,at:point,ring:ring) }
        wheel.inputs=inputs;wheel.text=text
        if layered { wheel.setMenus(menus,open:open,selectFirst:keyboard) }
        else { wheel.setItems(items);wheel.selected=keyboard ? 0:nil }
        WheelPanelStyle.reveal(panel,fadeIn:!exists)
        if keyboard { panel.makeKey();panel.makeFirstResponder(wheel) }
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
        state.inputs=inputs;if let action=item.action { state.perform(action) };if let op=item.operation { state.select(op) }
    }
    private func runText(_ action:TextAction,_ text:String?) {
        guard let text,!textApplied else { return }
        textApplied=true;state.onTextAction?(action,text)
    }
    // The text stays after hide(): a drop that arrives just after the drag ended still needs it.
    func hide() {
        unpin();panel?.orderOut(nil)
        if let monitor=keyMonitor { NSEvent.removeMonitor(monitor);keyMonitor=nil }
    }
    func endDrag() {
        guard !keyboardMode else { return }
        // The mouse went up on a group: the drop pins the wheel, whichever of the two arrives first.
        if panel?.isVisible == true,wheel?.canPin == true { pin();return }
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
    /// The petals: the only ring of a single wheel, or the open fan of the file wheel.
    private(set) var items:[WheelItem]=[] { didSet { labelLayouts.removeAll() } }
    /// The groups of the file wheel. Empty for the wheels with one layer: web links, text and windows.
    private(set) var menus:[WheelMenu]=[] { didSet { groupLayouts.removeAll() } }
    var layered:Bool { !menus.isEmpty }
    private(set) var open:WheelGroup?
    /// The group under the pointer.
    private(set) var hovered:WheelGroup?
    /// The wheel stays after a drop on a group, and works with clicks.
    var pinned=false
    var canPin:Bool { hovered.map { group in menus.contains { $0.group == group && !$0.items.isEmpty } } ?? false }
    private var pending:(group:WheelGroup,patient:Bool,task:DispatchWorkItem)?
    private var lastDistance:CGFloat=0
    /// Where the pointer was when a scroll or an arrow key opened a group. The group stays open until the pointer moves away.
    private var anchor:NSPoint?
    private var labelLayouts:[Int:WheelLabelLayout.Content]=[:]
    private var groupLayouts:[Int:WheelLabelLayout.Content]=[:]
    private var labelBounds=NSRect.zero
    var inputs:[URL]=[]
    var selected:Int? {
        didSet {
            guard oldValue != selected else { return }
            needsDisplay=true
            if selected != nil { WheelFeedback.shared.selectionChanged() }
        }
    }
    var onSelect:((WheelItem)->Void)?
    var onCancel:(()->Void)?
    var onPin:(()->Void)?
    var onDragInputs:(([URL])->Void)?
    /// Set while the wheel shows the text actions for dragged text.
    var text:String?
    private var tracking:NSTrackingArea?
    override var acceptsFirstResponder:Bool { true }
    override init(frame:NSRect) { super.init(frame:frame);registerForDraggedTypes(WebLinkPayload.pasteboardTypes);setAccessibilityRole(.group);setAccessibilityLabel("Nar wheel") }
    required init?(coder:NSCoder) { fatalError() }
    override func updateTrackingAreas() { if let tracking { removeTrackingArea(tracking) };tracking=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],owner:self);addTrackingArea(tracking!);super.updateTrackingAreas() }

    // MARK: Content

    func setItems(_ items:[WheelItem]) {
        forget();still();menus=[];open=nil;self.items=items;selected=nil;contentChanged()
    }
    func setMenus(_ menus:[WheelMenu],open:WheelGroup?,selectFirst:Bool=false) {
        forget();still();self.menus=menus;self.open=nil;items=[];selected=nil
        if let open { openGroup(open,selectFirst:selectFirst) } else { contentChanged() }
    }
    /// Opens a group from an arrow key, a scroll or a click. False when the group has nothing to offer.
    @discardableResult func openGroup(_ group:WheelGroup,selectFirst:Bool=false)->Bool {
        guard let menu=menus.first(where:{ $0.group == group }),!menu.items.isEmpty else { return false }
        forget();anchor=window.map { convert($0.mouseLocationOutsideOfEventStream,from:nil) }
        unfold(menu);if selectFirst { selected=0 }
        return true
    }
    /// Scrolling moves to the next group that has something to offer.
    func openNextGroup(_ step:Int,selectFirst:Bool=false) {
        let filled=menus.filter { !$0.items.isEmpty }.map(\.group)
        guard !filled.isEmpty else { return }
        let next=open.flatMap { filled.firstIndex(of:$0) }.map { ($0+step+filled.count)%filled.count } ?? 0
        openGroup(filled[next],selectFirst:selectFirst)
    }
    private func forget() { pending?.task.cancel();pending=nil;hovered=nil;anchor=nil;entry=nil }
    private func unfold(_ menu:WheelMenu) {
        selected=nil;open=menu.group;items=menu.items
        if !menu.items.isEmpty { WheelFeedback.shared.selectionChanged() }
        // A group with nothing to offer does not move the tiles.
        if menu.items.isEmpty { contentChanged() } else { animate();updateAccessibility() }
    }

    // MARK: Opening

    /// From 0 to 1: how far the first layer has moved inward, and how far the second has grown.
    private var shrink:CGFloat=0,spread:CGFloat=1
    private var animation:Timer?
    /// The middle stays small from the first open group until the wheel closes.
    private var compact=false
    /// Where the pointer was when it opened the first group. The tiles move then, so nothing is chosen until the pointer moves on.
    private var entry:NSPoint?
    private func still() { animation?.invalidate();animation=nil;compact=false;shrink=0;spread=1 }
    /// The first layer moves inward and the second grows out of it, in one short movement.
    private func animate() {
        animation?.invalidate();animation=nil
        let from=shrink;compact=true
        guard NarMotion.enabled else { shrink=1;spread=1;contentMoved();return }
        spread=0
        let start=ProcessInfo.processInfo.systemUptime
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate();return }
                let part=min(1,(ProcessInfo.processInfo.systemUptime-start)/0.2),eased=1-pow(1-part,3)
                self.shrink=from+(1-from)*eased;self.spread=eased
                if part>=1 { timer.invalidate();self.animation=nil }
                self.contentMoved()
            }
        }
        RunLoop.main.add(timer,forMode:.common);animation=timer
        contentMoved()
    }
    private func contentMoved() { needsDisplay=true;updateMask() }
    private func contentChanged() { needsDisplay=true;updateMask();updateAccessibility() }
    /// The glass has the shape of the wheel, so nothing shows where the fan is closed.
    private func updateMask() {
        guard let glass=superview as? NSVisualEffectView else { return }
        guard bounds.width>0 else { return }
        let bounds=bounds,path=outline
        glass.maskImage=NSImage(size:bounds.size,flipped:false) { _ in NSColor.black.setFill();path.fill();return true }
        // The shadow follows the new shape once it is drawn.
        DispatchQueue.main.async { [weak self] in self?.window?.invalidateShadow() }
    }
    override func setFrameSize(_ size:NSSize) { super.setFrameSize(size);updateMask() }

    // MARK: Geometry

    var geometry:WheelGeometry {
        guard layered,let open,let index=menus.firstIndex(where:{ $0.group == open }) else { return WheelGeometry(bounds:bounds,count:items.count) }
        // Left to right at the top and the bottom, top to bottom at the sides.
        return WheelGeometry(bounds:bounds,count:items.count,layer:.fan(angle:groupGeometry.angle(index),step:items.contains { $0.symbol != nil } ? 40:min(34,342/CGFloat(max(1,items.count))),clockwise:index<2),shrink:1)
    }
    /// Where the first layer is, or where it moves to: the pointer never has to wait for the movement.
    var groupGeometry:WheelGeometry { WheelGeometry(bounds:bounds,count:menus.count,layer:.groups,shrink:compact ? 1:0) }
    /// The first layer as it is drawn now.
    private var movingGroups:WheelGeometry { var ring=groupGeometry;ring.shrink=shrink;return ring }
    /// The shape of the wheel.
    var outline:NSBezierPath { !layered ? geometry.ringOutline:WheelGeometry.outline(ring:movingGroups,fan:items.isEmpty ? nil:geometry,spread:spread) }
    private var hole:NSBezierPath { layered ? movingGroups.hole:geometry.hole }
    private var center:NSPoint { NSPoint(x:bounds.midX,y:bounds.midY) }
    func petal(_ index:Int)->NSBezierPath { geometry.petal(index) }
    override func draw(_ dirtyRect:NSRect) {
        if labelBounds != bounds { labelLayouts.removeAll();groupLayouts.removeAll();labelBounds=bounds }
        let backdrop=outline
        NSColor.windowBackgroundColor.withAlphaComponent(0.22).setFill();backdrop.fill()
        NSColor.gray.withAlphaComponent(0.17).setStroke();backdrop.lineWidth=0.7;backdrop.stroke()
        // The empty middle is frosted: the files behind the wheel must not look like a part of it.
        let hole=hole
        NSColor.windowBackgroundColor.withAlphaComponent(0.45).setFill();hole.fill()
        hole.lineWidth=0.7;hole.stroke()
        let geometry=geometry
        if layered { drawGroups() }
        // While the second layer opens, its tiles and labels grow out of the first and stay inside the glass.
        var growing=geometry;if layered { growing.spread=spread;growing.shrink=shrink }
        let away=(growing.radius+growing.inner-geometry.radius-geometry.inner)/2
        let context=NSGraphicsContext.current?.cgContext,fades=layered && spread<1
        if fades { context?.saveGState();backdrop.addClip();context?.setAlpha(spread);context?.beginTransparencyLayer(auxiliaryInfo:nil) }
        for (i,item) in items.enumerated() {
            drawPetal(item,path:growing.petal(i),room:geometry.petal(i),centers:geometry.labelCenters(i),offset:NSPoint(x:away*cos(geometry.angle(i) * .pi/180),y:away*sin(geometry.angle(i) * .pi/180)),scale:geometry.scale,lit:selected == i,cached:labelLayouts[i]) { labelLayouts[i]=$0 }
        }
        if fades { context?.endTransparencyLayer();context?.restoreGState() }
    }
    /// The first layer. The open group keeps a light tint; a group with nothing to offer is grey.
    private func drawGroups() {
        // The labels are laid out for the small ring, and move with their tiles.
        let ring=movingGroups,small=smallGroups
        for (i,menu) in menus.enumerated() {
            let angle=ring.angle(i) * .pi/180,away=(1-shrink)*WheelGeometry.shift*ring.scale
            let item=WheelItem(title:menu.group.title,symbol:menu.group.symbol)
            drawPetal(item,path:ring.petal(i),room:small.petal(i),centers:small.labelCenters(i),offset:NSPoint(x:away*cos(angle),y:away*sin(angle)),scale:ring.scale,lit:false,tinted:menu.group == open,grey:menu.items.isEmpty,cached:groupLayouts[i]) { groupLayouts[i]=$0 }
        }
    }
    /// The first layer in its small form, which the labels are fitted to.
    private var smallGroups:WheelGeometry { var ring=groupGeometry;ring.shrink=1;return ring }
    private func drawPetal(_ item:WheelItem,path:NSBezierPath,room:@autoclosure()->NSBezierPath,centers:@autoclosure()->[NSPoint],offset:NSPoint = .zero,scale:CGFloat,lit:Bool,tinted:Bool=false,grey:Bool=false,cached:WheelLabelLayout.Content?,store:(WheelLabelLayout.Content)->Void) {
        // Flat tiles without outlines: the room between them separates them.
        if lit { WheelColor.highlight.setFill();path.fill() }
        else {
            NSColor.controlBackgroundColor.withAlphaComponent(grey ? 0.22:0.92).setFill();path.fill()
            if tinted { WheelColor.highlight.withAlphaComponent(0.24).setFill();path.fill() }
        }
        let foreground=grey ? NSColor.labelColor.withAlphaComponent(0.28):lit ? WheelColor.ink:NSColor.labelColor
        let source=item.symbol.flatMap { NSImage(systemSymbolName:$0,accessibilityDescription:item.title) }
        let baseFont=NSFont.systemFont(ofSize:11*scale,weight:.semibold)
        let font=baseFont.fontDescriptor.withDesign(.rounded).flatMap{NSFont(descriptor:$0,size:baseFont.pointSize)} ?? baseFont
        var layout:WheelLabelLayout.Content
        if let cached { layout=cached }
        else {
            layout=WheelLabelLayout.fitted(L10n.text(item.title),font:font,color:.labelColor,
                                           inside:room(),centers:centers(),
                                           maximumWidth:84*scale,iconSize:source == nil ? nil:21*scale,scale:scale)
            store(layout)
        }
        if offset != .zero { layout=layout.moved(to:NSPoint(x:layout.bounds.midX+offset.x,y:layout.bounds.midY+offset.y)) }
        if let placement=item.windowPlacement,let slot=layout.iconRect {
            WindowPlacementGlyph.draw(placement,in:slot,color:foreground)
        } else if let source,let slot=layout.iconRect {
            let image=source.withSymbolConfiguration(.init(paletteColors:[foreground])) ?? source
            image.isTemplate=false
            let fit=min(slot.width/max(1,image.size.width),slot.height/max(1,image.size.height))
            let size=NSSize(width:image.size.width*fit,height:image.size.height*fit)
            image.draw(in:NSRect(x:slot.midX-size.width/2,y:slot.midY-size.height/2,width:size.width,height:size.height))
        }
        WheelLabelLayout.draw(layout,color:foreground)
    }
    /// Uses the same rendered label geometry; never substitutes a test-only layout.
    func labelAuditIssues()->[String] {
        let geometry=geometry,ring=smallGroups
        return items.enumerated().flatMap { auditIssues(labelLayouts[$0],inside:geometry.petal($0),scale:geometry.scale,title:$1.title) }
            + menus.enumerated().flatMap { auditIssues(groupLayouts[$0],inside:ring.petal($0),scale:ring.scale,title:$1.group.title) }
    }
    private func auditIssues(_ layout:WheelLabelLayout.Content?,inside path:NSBezierPath,scale:CGFloat,title:String)->[String] {
        guard let layout else { return ["Wheel label did not render: "+title] }
        var issues:[String]=[]
        if !WheelLabelLayout.fits(layout,inside:path,padding:3.5*scale) {issues.append("Wheel label is clipped: "+title)}
        for line in layout.lines where abs(line.ink.midX-layout.textRect.midX)>0.5*scale {issues.append("Wheel line is not centered: "+line.text)}
        return issues
    }

    // MARK: Pointer

    func updateSelection(_ point:NSPoint) {
        if let entry {
            if hypot(point.x-entry.x,point.y-entry.y)<10*geometry.scale { selected=nil;hovered=open;return }
            self.entry=nil
        }
        let geometry=geometry
        selected=geometry.index(at:point)
        guard layered else { return }
        let distance=hypot(point.x-center.x,point.y-center.y),outward=distance-lastDistance>0.5
        lastDistance=distance
        let ring=groupGeometry
        hovered=selected == nil ? ring.index(at:point).map { menus[$0].group }:nil
        if let anchor,hypot(point.x-anchor.x,point.y-anchor.y)<8 { return }
        anchor=nil
        guard let hovered,hovered != open else { pending?.task.cancel();pending=nil;return }
        guard open != nil else { if !compact { entry=point };rest(on:hovered);return }
        if let pending,pending.group == hovered,pending.patient || !outward { return }
        // On the way to an item at the end of the fan the pointer can cross another group.
        // A pointer that moves outward gets more time before that group opens.
        pending?.task.cancel()
        let task=DispatchWorkItem { [weak self] in
            guard let self,self.hovered == hovered else { return }
            self.pending=nil;self.rest(on:hovered)
        }
        pending=(hovered,outward,task)
        DispatchQueue.main.asyncAfter(deadline:.now()+(outward ? 0.28:0.09),execute:task)
    }
    /// The pointer rests on a group. A grey group closes the fan.
    private func rest(on group:WheelGroup) {
        guard let menu=menus.first(where:{ $0.group == group }),open != group else { return }
        pending?.task.cancel();pending=nil
        unfold(menu)
    }
    private func leave() { selected=nil;hovered=nil;pending?.task.cancel();pending=nil }
    func updateAccessibility() {
        setAccessibilityLabel(L10n.text(inputs.first?.isFileURL == false ? "Nar web media wheel":"Nar wheel"))
        func child(_ label:String,_ path:NSBezierPath,enabled:Bool=true,_ press:@escaping()->Void)->WheelAccessibilityItem {
            let child=WheelAccessibilityItem();child.setAccessibilityRole(.button);child.setAccessibilityEnabled(enabled);child.setAccessibilityLabel(L10n.text(label));child.setAccessibilityParent(self)
            if let window { child.setAccessibilityFrame(window.convertToScreen(convert(path.bounds,to:nil))) }
            // An assistive app can still hold a petal of a closed or redrawn wheel; only the shown wheel's own petals act.
            child.activate = { [weak self,weak child] in guard let self,let child,self.window?.isVisible == true,self.accessibilityChildren()?.contains(where:{($0 as AnyObject) === child}) == true else { return false };press();return true };return child
        }
        let ring=groupGeometry,geometry=geometry
        let groups=menus.enumerated().map { index,menu in child(menu.group.title,ring.petal(index),enabled:!menu.items.isEmpty) { [weak self] in self?.openGroup(menu.group) } }
        let petals=items.enumerated().map { index,item in child(item.operation?.title ?? item.title,geometry.petal(index)) { [weak self] in self?.onSelect?(item) } }
        setAccessibilityChildren(groups+petals)
    }
    override func mouseMoved(with event:NSEvent) { updateSelection(convert(event.locationInWindow,from:nil)) }
    override func mouseExited(with event:NSEvent) { leave() }
    override func mouseDown(with event:NSEvent) {
        updateSelection(convert(event.locationInWindow,from:nil))
        if let selected { onSelect?(items[selected]) }
        else if let hovered { openGroup(hovered) }
        else { onCancel?() }
    }
    override func keyDown(with event:NSEvent) {
        switch event.keyCode {
        case 53,48: onCancel?()
        // In the file wheel, up and down move between the groups.
        case 126 where layered: openNextGroup(-1,selectFirst:true)
        case 125 where layered: openNextGroup(1,selectFirst:true)
        case 123,126: if !items.isEmpty { selected=((selected ?? 0)-1+items.count)%items.count }
        case 124,125: if !items.isEmpty { selected=((selected ?? -1)+1)%items.count }
        case 115: selected=items.isEmpty ? nil:0
        case 119: selected=items.isEmpty ? nil:items.count-1
        // A held key is one press: its auto-repeat must not pick the petal the keyboard wheel preselects.
        case 36,49: if !event.isARepeat,let selected { onSelect?(items[selected]) }
        default: break
        }
    }
    /// During a drag, DragMonitor takes the scroll first to change the group; any other scroll closes the wheel.
    override func scrollWheel(with event:NSEvent) { onCancel?() }
    private var dragged=DragContents()
    private func incoming(_ sender:NSDraggingInfo)->Bool {
        if text != nil {
            guard sender.draggingPasteboard.string(forType:.string) != nil else { return false }
            updateSelection(convert(sender.draggingLocation,from:nil));return true
        }
        dragged.read(sender.draggingPasteboard,wantsText:false)
        let urls=dragged.urls
        guard !urls.isEmpty else { return false }
        // Many dragged files cover the petals. Over the wheel, macOS gathers them into one small stack at the
        // pointer (as over the Dock); they spread out again when the drag leaves the wheel.
        if sender.draggingFormation != .stack { sender.draggingFormation = .stack }
        if urls != inputs { onDragInputs?(urls) }
        // show() refuses new inputs while a job runs; the petals still belong to the old ones.
        guard urls == inputs else { leave();return false }
        updateSelection(convert(sender.draggingLocation,from:nil));return true
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard incoming(sender) else { return [] }
        shrinkPicture(sender);return .copy
    }
    /// The dragged files become one small picture in the middle, so they never cover the petals.
    /// macOS brings back the full picture when the drag leaves the wheel.
    private func shrinkPicture(_ sender:NSDraggingInfo) {
        guard text == nil else { return }
        let side=44*geometry.scale,point=convert(sender.draggingLocation,from:nil)
        var shared:NSImage?
        sender.enumerateDraggingItems(options:[],for:self,classes:[NSPasteboardItem.self],searchOptions:[:]) { [inputs] item,index,_ in
            // The files under the first few are not visible, so they need no picture of their own.
            let image:NSImage
            if index>=4,let shared { image=shared }
            else {
                let own=item.imageComponents?.first { $0.key == .icon }?.contents as? NSImage
                image=own ?? (inputs.indices.contains(index) && inputs[index].isFileURL ? NSWorkspace.shared.icon(forFile:inputs[index].path):NSWorkspace.shared.icon(for:.url))
                shared=image
            }
            let fit=side/max(1,image.size.width,image.size.height),size=NSSize(width:image.size.width*fit,height:image.size.height*fit)
            item.setDraggingFrame(NSRect(x:point.x-size.width/2,y:point.y-size.height/2,width:size.width,height:size.height),contents:image)
        }
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation { incoming(sender) ? .copy:[] }
    override func draggingExited(_ sender:NSDraggingInfo?) { leave() }
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool { selected != nil || canPin || pinned }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard incoming(sender) else { onCancel?();return false }
        if let selected,items.indices.contains(selected) { onSelect?(items[selected]);return true }
        guard canPin || pinned else { onCancel?();return false }
        if let hovered { rest(on:hovered) }
        onPin?();return true
    }
    override func concludeDragOperation(_ sender:NSDraggingInfo?) { if !pinned { onCancel?() } }
}
final class WheelAccessibilityItem:NSAccessibilityElement {
    var activate:(()->Bool)?
    override func accessibilityPerformPress()->Bool { activate?() ?? false }
}

@MainActor final class DragMonitor {
    private var watch:Int?
    private var contents=DragContents()
    private var request=WheelRequest()
    private var shown:Bool { request.shown }
    private var downOrigin=NSPoint.zero
    private var session=DragPasteboardSession()
    private var traceState=""
    /// The dragged items once a drag is under way (moved and fresh), so scrolling can open the wheel.
    private var dragURLs:[URL]?
    /// Selected text being dragged, when text actions are available. ⌘ or a scroll opens its wheel.
    private var dragText:String?
    private var stepper=ScrollStepper()
    /// The sign of the first scroll step of this drag: that way is forward.
    private var forward=0
    private var scrollMonitors:[Any]=[]
    let onActivate:([URL],NSPoint)->Void
    /// Called with 1 or -1 when a scroll moves on in an open file wheel.
    var onScroll:((Int)->Void)?
    let onEnd:()->Void
    /// True when the wheel is open at this point of the screen.
    var isOnWheel:((NSPoint)->Bool)?
    /// Called when selected text is dragged with ⌘ held and an AI service is in use.
    var onText:((String,NSPoint)->Void)?
    init(onEnd:@escaping()->Void,onActivate:@escaping([URL],NSPoint)->Void) {
        self.onEnd=onEnd
        self.onActivate=onActivate
        watch=PointerWatch.shared.add(began:{ [weak self] point in
            self?.downOrigin=point;self?.session.began(changeCount:NSPasteboard(name:.drag).changeCount)
        },tick:{ [weak self] in self?.tick() })
        // Over Finder the global monitor sees the scroll; over Nar's own wheel the local one does,
        // and swallows it so the wheel does not treat it as a cancel. Neither needs a permission.
        if let global=NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in MainActor.assumeIsolated { _=self?.scrolled(event) } }) { scrollMonitors.append(global) }
        if let local=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in
            let used=MainActor.assumeIsolated { self?.scrolled(event) == true }
            return used ? nil:event
        }) { scrollMonitors.append(local) }
    }
    /// Scrolling during a drag opens the wheel, then opens its groups one after the other.
    /// Returns true when the scroll was used.
    private func scrolled(_ event:NSEvent)->Bool {
        guard UserDefaults.standard.bool(forKey:"enabled") else { return false }
        // Text has one menu: the first scroll step opens it, as for files and web media.
        if dragText != nil {
            let step=stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
            if step != 0 { request.scrolled();tick() }
            return true
        }
        guard let urls=dragURLs else { return false }
        let step=stepper.step(deltaY:Double(event.scrollingDeltaY),precise:event.hasPreciseScrollingDeltas,momentum:!event.momentumPhase.isEmpty,time:event.timestamp)
        guard step != 0 else { return true }
        if !shown || isOnWheel?(NSEvent.mouseLocation) == false { request.scrolled();tick() }
        else if urls.first?.isFileURL != false {
            // The first direction is forward: keep scrolling that way for the next group, the other way to go back.
            if forward == 0 { forward=step }
            onScroll?((step>0) == (forward>0) ? 1:-1)
        }
        return true
    }
    private func tick() {
        let down=PointerWatch.shared.down
        let globalFlags=NSEvent.ModifierFlags(rawValue:UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        let flags=NSEvent.modifierFlags.union(globalFlags).intersection([.shift,.command,.control,.option])
        let board=NSPasteboard(name:.drag)
        let fresh=session.isFresh(changeCount:board.changeCount)
        if !down { session.ended(changeCount:board.changeCount) }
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
            request=WheelRequest();dragURLs=nil;dragText=nil;forward=0;stepper.reset();return
        }
        let point=NSEvent.mouseLocation
        guard hypot(point.x-downOrigin.x,point.y-downOrigin.y)>4,fresh else { return }
        // Selected text opens the text actions, when an AI service is in use: with ⌘ held,
        // or with a scroll, the same two ways as files.
        contents.read(board,wantsText:onText != nil && AIConnectionStore.shared.hasActiveService)
        if let text=contents.text {
            dragText=text
            guard request.opens(keyHeld:WheelKey.isHeld(flags),pointerOnWheel:isOnWheel?(point) == true) else { return }
            onText?(text,point);return
        }
        let urls=contents.urls
        guard !urls.isEmpty else { return }
        dragURLs=urls
        guard request.opens(keyHeld:WheelKey.isHeld(flags),pointerOnWheel:isOnWheel?(point) == true) else { return }
        onActivate(urls,point)
    }
}
