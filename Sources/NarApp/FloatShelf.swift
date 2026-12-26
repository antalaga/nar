import AppKit
import NarCore
import QuickLookUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

enum FloatShelfEdge:String,CaseIterable { case top,right,bottom,left }

/// Float: a small panel that holds files so they can be dragged into any app later. The files stay where they are.
/// Open, it is a panel: a top bar to move it, the file list, and buttons. Minimized, it is a small card:
/// a click opens it, a drag carries all files, and the dotted grip moves it.
@MainActor final class FloatShelfController:NSWindowController,NSWindowDelegate,NSCollectionViewDataSource,NSCollectionViewDelegate,@preconcurrency QLPreviewPanelDataSource,@preconcurrency QLPreviewPanelDelegate,NSMenuItemValidation,NSMenuDelegate {
    var onClose:(()->Void)?
    /// A move that must copy to another disk goes to Nar's job queue.
    var onMoveToOtherDisk:(([URL],URL)->Void)?
    private(set) var isExpanded=true
    private(set) var attachedEdge:FloatShelfEdge?
    var urls:[URL] { items.map(\.url) }
    var selectedURLs:[URL] { selectedIndices.map{items[$0].url} }
    static let panelWidth:CGFloat=360,cardSize=NSSize(width:200,height:84)
    static let rowHeight:CGFloat=60,headerHeight:CGFloat=52,footerHeight:CGFloat=58
    /// The size the person last gave the open panel.
    static let sizeKey="floatPanelSize"
    static let minimumPanelSize=NSSize(width:300,height:260)

    private var items:[ShelfFile]=[]
    private let surface=ShelfDropSurface()
    private let header=ShelfMoveHeader()
    private let titleLabel=NSTextField(labelWithString:"")
    private let headerIcon=NSImageView()
    private let minimizeButton=NSButton()
    private let closeButton=NSButton()
    private let separator=NSBox()
    private let collection=ShelfCollectionView()
    private let scroll=NSScrollView()
    private let flow=ShelfColumnLayout()
    private let footer=NSStackView()
    private var shareButton:NSButton!
    private var moveButton:NSButton!
    private var removeButton:NSButton!
    private let card=ShelfCard()
    private let resizeGrip=ShelfResizeGrip()
    private let glass=ShelfBackdrop()
    private var isAdjustingFrame=false
    private let filePreview=FilePreview()
    private var previewItems:[ShelfPreviewItem]=[]
    private var sharingPicker:NSSharingServicePicker?
    private var typeBuffer=""
    private var lastTypeTime:TimeInterval=0
    private var isClosed=false
    private var draggedIDs:Set<UUID>=[]
    private var languageObserver:NSObjectProtocol?
    private var selectedIndices:[Int] { collection.selectionIndexPaths.map(\.item).filter{items.indices.contains($0)}.sorted() }
    private var actionURLs:[URL] { selectedURLs.isEmpty ? urls:selectedURLs }

    init(urls:[URL]) {
        let panel=ShelfPanel(contentRect:NSRect(origin:.zero,size:NSSize(width:Self.panelWidth,height:300)),styleMask:[.borderless,.nonactivatingPanel,.resizable],backing:.buffered,defer:false)
        super.init(window:panel)
        panel.setAccessibilityRole(.window);panel.setAccessibilitySubrole(.standardWindow)
        panel.title="Float";panel.level = .floating;panel.isFloatingPanel=true;panel.hidesOnDeactivate=false;panel.becomesKeyOnlyIfNeeded=false
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary];panel.isReleasedWhenClosed=false;panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true
        panel.minSize=Self.cardSize
        panel.delegate=self;panel.contentView=surface
        buildContent();append(urls)
        let pointer=NSEvent.mouseLocation,visible=(NSScreen.screens.first{$0.frame.contains(pointer)} ?? NSScreen.main)?.visibleFrame ?? .zero
        let size=panelSize(in:visible)
        panel.setFrame(NSRect(x:max(visible.minX,min(visible.maxX-size.width,pointer.x+24)),y:max(visible.minY,min(visible.maxY-size.height,pointer.y-size.height/2)),width:size.width,height:size.height),display:false)
        panel.onKey={ [weak self] in self?.handleKey($0) ?? false }
        languageObserver=NotificationCenter.default.addObserver(forName:.narLanguageChanged,object:nil,queue:.main){ [weak self] _ in Task { @MainActor in self?.updateLabels() } }
    }
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func showWindow(_ sender:Any?) {
        super.showWindow(sender);window?.makeKeyAndOrderFront(sender);window?.makeFirstResponder(isExpanded ? collection:card)
    }

    func append(_ urls:[URL]) {
        let previousSelection=Set(selectedIndices.map{items[$0].id})
        var present=Set(items.flatMap{Self.pathKeys($0.url)})
        for url in urls where url.isFileURL {
            let canonical=url.standardizedFileURL,keys=Self.pathKeys(canonical)
            if present.isDisjoint(with:keys) { present.formUnion(keys);items.append(ShelfFile(url:canonical)) }
        }
        reload(preserving:previousSelection)
        if isExpanded { setExpanded(true,forceLayout:true) }
    }
    /// A case variant or symlinked spelling of an existing file's path is the same file.
    private static func pathKeys(_ url:URL)->[String] {
        [url.standardizedFileURL.path]+[(try? url.resourceValues(forKeys:[.canonicalPathKey]))?.canonicalPath].compactMap{$0}
    }

    func attach(to edge:FloatShelfEdge?) {
        attachedEdge=edge
        (window as? ShelfPanel)?.allowsTucking = edge == .top && !isExpanded
        if let edge,let window,let screen=window.screen ?? NSScreen.main {
            var frame=window.frame;let visible=screen.visibleFrame
            switch edge {
            case .left:frame.origin.x=visible.minX
            case .right:frame.origin.x=visible.maxX-frame.width
            case .top:frame.origin.y=visible.maxY-frame.height
            case .bottom:frame.origin.y=visible.minY
            }
            frame.origin.x=max(visible.minX,min(visible.maxX-frame.width,frame.minX));frame.origin.y=max(visible.minY,min(visible.maxY-frame.height,frame.minY))
            // A minimized card at the top edge tucks up and leaves a small tab visible.
            if !isExpanded,edge == .top { frame.origin.y=visible.maxY-frame.height+40 }
            setFrame(frame,animate:true)
        }
        updateLabels()
    }

    // MARK: Layout

    private func buildContent() {
        glass.material = .popover;glass.blendingMode = .behindWindow;glass.state = .active
        glass.wantsLayer=true;glass.layer?.cornerRadius=14;glass.layer?.masksToBounds=true
        glass.autoresizingMask=[.width,.height];glass.frame=surface.bounds;surface.addSubview(glass)
        surface.onFilesDropped={ [weak self] urls in self?.append(urls) }
        surface.onDropHighlight={ [weak self] active in self?.glass.highlight=active }
        surface.isOwnDrag={ [weak self] info in guard let self,let source=info.draggingSource as? NSView else { return false };return source.window === self.window }
        header.onMoveEnded={ [weak self] in self?.snapAfterMove() }
        header.toolTip=L10n.text("Drag here to move Float")

        titleLabel.font = .systemFont(ofSize:15,weight:.bold);titleLabel.lineBreakMode = .byTruncatingTail
        headerIcon.image=NSImage(systemSymbolName:"tray.full.fill",accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:16,weight:.semibold))
        headerIcon.contentTintColor=NarPalette.gold;headerIcon.wantsLayer=true;headerIcon.layer?.cornerRadius=9
        headerIcon.layer?.backgroundColor=NarPalette.gold.withAlphaComponent(0.16).cgColor
        for (control,symbol,action,id) in [(minimizeButton,"minus.circle.fill",#selector(minimize),"float.collapse"),(closeButton,"xmark.circle.fill",#selector(closeShelf),"float.close")] {
            control.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:17,weight:.regular))
            control.bezelStyle = .inline;control.isBordered=false;control.target=self;control.action=action;control.contentTintColor = .secondaryLabelColor
            control.setAccessibilityIdentifier(id)
        }
        for view in [headerIcon,titleLabel,minimizeButton,closeButton] as [NSView] { view.translatesAutoresizingMaskIntoConstraints=false;header.addSubview(view) }
        header.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(header)
        separator.boxType = .separator;separator.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(separator)

        flow.itemHeight=Self.rowHeight;flow.minimumLineSpacing=4;flow.sectionInset=NSEdgeInsets(top:8,left:10,bottom:8,right:10)
        collection.collectionViewLayout=flow;collection.dataSource=self;collection.delegate=self;collection.isSelectable=true;collection.allowsMultipleSelection=true;collection.allowsEmptySelection=true;collection.backgroundColors=[.clear]
        collection.register(ShelfCollectionItem.self,forItemWithIdentifier:NSUserInterfaceItemIdentifier("FloatFile"))
        collection.setDraggingSourceOperationMask([.copy,.move,.link],forLocal:false);collection.setDraggingSourceOperationMask([.copy,.move],forLocal:true)
        // Drops go to the surface behind the list: it accepts files anywhere on Float, open or minimized.
        // The list itself does not take drops (its one-column layout has no drop positions).
        collection.unregisterDraggedTypes()
        collection.onDoubleClick={ [weak self] in self?.openSelection() }
        collection.onKey={ [weak self] event in self?.handleKey(event) ?? false }
        collection.contextMenu={ [weak self] in self?.makeContextMenu() }
        collection.frame=NSRect(x:0,y:0,width:Self.panelWidth,height:200);collection.autoresizingMask=[.width]
        collection.setAccessibilityIdentifier("float.files")
        scroll.documentView=collection;scroll.hasVerticalScroller=true;scroll.hasHorizontalScroller=false;scroll.autohidesScrollers=true;scroll.drawsBackground=false;scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(scroll)

        // Share includes AirDrop. To carry files, select them (⌘A for all) and drag them out.
        shareButton=footerButton("Share","square.and.arrow.up",#selector(shareSelection))
        moveButton=footerButton("Move","folder",#selector(moveSelection))
        removeButton=footerButton("Remove","minus.circle",#selector(removeSelection))
        footer.orientation = .vertical;footer.alignment = .width;footer.edgeInsets=NSEdgeInsets(top:10,left:18,bottom:14,right:18)
        footer.addArrangedSubview(row([shareButton,moveButton,removeButton]))
        footer.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(footer)

        resizeGrip.translatesAutoresizingMaskIntoConstraints=false;resizeGrip.toolTip=L10n.text("Drag to resize")
        resizeGrip.onResizeEnded={ [weak self] in guard let self,let size=self.window?.frame.size,self.isExpanded else { return };UserDefaults.standard.set([Double(size.width),Double(size.height)],forKey:Self.sizeKey) }
        surface.addSubview(resizeGrip)
        card.urls={ [weak self] in self?.urls ?? [] }
        card.onClick={ [weak self] in self?.setExpanded(true) }
        card.onDragBegan={ [weak self] in self?.draggedIDs=Set(self?.items.map(\.id) ?? []) }
        card.onDragEnded={ [weak self] point,operation in self?.refreshAfterDrag(at:point,operation:operation) }
        card.onMoveEnded={ [weak self] in self?.snapAfterMove() }
        card.contextMenu={ [weak self] in self?.makeContextMenu() }
        card.setAccessibilityIdentifier("float.carry");card.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(card)

        // The panel parts attach to the window only while open; hidden, they would still hold its size.
        panelConstraints=[
            header.leadingAnchor.constraint(equalTo:surface.leadingAnchor),header.trailingAnchor.constraint(equalTo:surface.trailingAnchor),header.topAnchor.constraint(equalTo:surface.topAnchor),
            separator.leadingAnchor.constraint(equalTo:surface.leadingAnchor),separator.trailingAnchor.constraint(equalTo:surface.trailingAnchor),
            scroll.leadingAnchor.constraint(equalTo:surface.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:surface.trailingAnchor),
            footer.leadingAnchor.constraint(equalTo:surface.leadingAnchor),footer.trailingAnchor.constraint(equalTo:surface.trailingAnchor),footer.bottomAnchor.constraint(equalTo:surface.bottomAnchor)
        ]
        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant:Self.headerHeight),
            headerIcon.leadingAnchor.constraint(equalTo:header.leadingAnchor,constant:14),headerIcon.centerYAnchor.constraint(equalTo:header.centerYAnchor),
            headerIcon.widthAnchor.constraint(equalToConstant:32),headerIcon.heightAnchor.constraint(equalToConstant:32),
            titleLabel.leadingAnchor.constraint(equalTo:headerIcon.trailingAnchor,constant:10),titleLabel.centerYAnchor.constraint(equalTo:header.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo:minimizeButton.leadingAnchor,constant:-8),
            closeButton.trailingAnchor.constraint(equalTo:header.trailingAnchor,constant:-10),closeButton.centerYAnchor.constraint(equalTo:header.centerYAnchor),
            minimizeButton.trailingAnchor.constraint(equalTo:closeButton.leadingAnchor,constant:-4),minimizeButton.centerYAnchor.constraint(equalTo:header.centerYAnchor),
            separator.topAnchor.constraint(equalTo:header.bottomAnchor),
            scroll.topAnchor.constraint(equalTo:separator.bottomAnchor),scroll.bottomAnchor.constraint(equalTo:footer.topAnchor),
            footer.heightAnchor.constraint(equalToConstant:Self.footerHeight),
            resizeGrip.trailingAnchor.constraint(equalTo:surface.trailingAnchor),resizeGrip.bottomAnchor.constraint(equalTo:surface.bottomAnchor),
            resizeGrip.widthAnchor.constraint(equalToConstant:16),resizeGrip.heightAnchor.constraint(equalToConstant:16),
            card.leadingAnchor.constraint(equalTo:surface.leadingAnchor),card.trailingAnchor.constraint(equalTo:surface.trailingAnchor),card.topAnchor.constraint(equalTo:surface.topAnchor),card.bottomAnchor.constraint(equalTo:surface.bottomAnchor)
        ])
        updatePresentation();updateLabels()
    }
    private func footerButton(_ title:String,_ symbol:String,_ action:Selector)->NSButton {
        let button=NSButton(title:L10n.text(title),image:NSImage(systemSymbolName:symbol,accessibilityDescription:nil) ?? NSImage(),target:self,action:action)
        button.imagePosition = .imageLeading;button.bezelStyle = .rounded;button.controlSize = .large;button.font = .systemFont(ofSize:12,weight:.medium)
        button.identifier=NSUserInterfaceItemIdentifier(title);button.setAccessibilityIdentifier("float."+title.lowercased())
        return button
    }
    private func row(_ views:[NSView])->NSStackView {
        let stack=NSStackView(views:views);stack.orientation = .horizontal;stack.distribution = .fillEqually;stack.spacing=6
        stack.translatesAutoresizingMaskIntoConstraints=false
        for view in views { view.heightAnchor.constraint(equalToConstant:34).isActive=true }
        return stack
    }
    private var panelConstraints:[NSLayoutConstraint]=[]
    private func updatePresentation() {
        for view in [header,separator,scroll,footer,resizeGrip] as [NSView] { view.isHidden = !isExpanded }
        if isExpanded { NSLayoutConstraint.activate(panelConstraints) } else { NSLayoutConstraint.deactivate(panelConstraints) }
        card.isHidden=isExpanded
        glass.layer?.cornerRadius=isExpanded ? 14:16
    }
    private func reload(preserving ids:Set<UUID>=[]) {
        collection.reloadData();collection.selectionIndexPaths=Set(items.enumerated().filter{ids.contains($0.element.id)}.map{IndexPath(item:$0.offset,section:0)})
        flow.invalidateLayout();updateLabels();updatePreviewIfVisible()
    }
    private func showProblem(_ text:String) {
        guard let window else { return }
        let alert=NSAlert();alert.messageText=L10n.text(text);alert.alertStyle = .warning
        alert.beginSheetModal(for:window)
    }
    private func updateLabels() {
        let selected=selectedIndices.count,count=items.count
        titleLabel.stringValue=count == 0 ? "Float":"Float · \(count)"
        collection.emptyMessage=count==0 ? L10n.text("Drop files here"):""
        card.fileURLs=urls;card.needsDisplay=true
        shareButton?.isEnabled=count>0;moveButton?.isEnabled=count>0
        removeButton?.isEnabled=selected>0
        // The buttons use the selected files, or all files when none is selected.
        shareButton?.toolTip=L10n.text("Share or AirDrop");moveButton?.toolTip=L10n.text("Move to another folder")
        removeButton?.toolTip=L10n.text("Take out of Float (the files stay)")
        minimizeButton.toolTip=L10n.text("Minimize");minimizeButton.setAccessibilityLabel(minimizeButton.toolTip)
        closeButton.toolTip=L10n.text("Close");closeButton.setAccessibilityLabel(closeButton.toolTip)
        collection.setAccessibilityLabel(L10n.text("Files in Float"))
        window?.title="Float · \(count)"
    }
    private func panelSize(in visible:NSRect)->NSSize {
        if let saved=UserDefaults.standard.array(forKey:Self.sizeKey) as? [Double],saved.count == 2 {
            return NSSize(width:min(visible.width-16,max(Self.minimumPanelSize.width,saved[0])),height:min(visible.height-16,max(Self.minimumPanelSize.height,saved[1])))
        }
        let list=items.isEmpty ? 260:CGFloat(max(4,min(items.count,8)))*(Self.rowHeight+4)+16
        return NSSize(width:Self.panelWidth,height:min(visible.height-16,Self.headerHeight+1+list+Self.footerHeight))
    }
    private func setFrame(_ frame:NSRect,animate:Bool) {
        guard let window else { return }
        guard animate,NarMotion.enabled else { isAdjustingFrame=true;window.setFrame(frame,display:true);isAdjustingFrame=false;return }
        isAdjustingFrame=true
        NSAnimationContext.runAnimationGroup({ context in context.duration=0.18;window.animator().setFrame(frame,display:true) },completionHandler:{ [weak self] in Task { @MainActor in self?.isAdjustingFrame=false } })
    }
    private func snapAfterMove() {
        guard let window,let screen=window.screen ?? NSScreen.main else { return }
        let f=window.frame,v=screen.visibleFrame
        let distances:[(FloatShelfEdge,CGFloat)]=[(.left,abs(f.minX-v.minX)),(.right,abs(f.maxX-v.maxX)),(.top,abs(f.maxY-v.maxY)),(.bottom,abs(f.minY-v.minY))]
        if let nearest=distances.min(by:{$0.1<$1.1}),nearest.1<=20 { attach(to:nearest.0) }
        else { attach(to:nil) }
    }
    func windowDidMove(_ notification:Notification) {
        guard !isAdjustingFrame,let edge=attachedEdge,let window,let screen=window.screen else { return }
        let f=window.frame,v=screen.visibleFrame,distance:CGFloat
        switch edge { case .left:distance=abs(f.minX-v.minX);case .right:distance=abs(f.maxX-v.maxX);case .top:distance=abs(f.maxY-v.maxY);case .bottom:distance=abs(f.minY-v.minY) }
        if distance>35 { attachedEdge=nil;updateLabels() }
    }
    /// A drag on the panel's edge sizes it; Float keeps that size from then on.
    func windowDidEndLiveResize(_ notification:Notification) {
        guard isExpanded,let size=window?.frame.size else { return }
        UserDefaults.standard.set([Double(size.width),Double(size.height)],forKey:Self.sizeKey)
    }
    func windowDidResize(_ notification:Notification) {
        collection.frame.size.width=scroll.contentSize.width;flow.invalidateLayout()
        if let edge=attachedEdge,!isAdjustingFrame { attach(to:edge) }
    }
    func windowWillClose(_ notification:Notification) {
        guard !isClosed else { return };isClosed=true;filePreview.close()
        if QLPreviewPanel.sharedPreviewPanelExists(),let panel=QLPreviewPanel.shared(),panel.delegate === self { panel.orderOut(nil);panel.delegate=nil;panel.dataSource=nil }
        for item in items { item.releaseScope() };items=[];previewItems=[]
        onClose?()
    }

    @objc private func closeShelf() { close() }
    @objc private func minimize() { setExpanded(false) }
    func setExpanded(_ value:Bool,forceLayout:Bool=false) {
        guard (isExpanded != value || forceLayout),let window else { return }
        let old=window.frame;isExpanded=value
        (window as? ShelfPanel)?.allowsTucking = attachedEdge == .top && !value
        updatePresentation()
        // The open panel can be resized by its edges; the minimized card keeps its size.
        window.minSize=value ? Self.minimumPanelSize:Self.cardSize
        window.maxSize=value ? NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude):Self.cardSize
        let visible=(window.screen ?? NSScreen.main)?.visibleFrame ?? old
        let size=value ? panelSize(in:visible):Self.cardSize
        var origin=NSPoint(x:old.minX,y:old.maxY-size.height)
        if attachedEdge == .right { origin.x=old.maxX-size.width }
        if attachedEdge == .bottom { origin.y=old.minY }
        origin.x=max(visible.minX,min(visible.maxX-size.width,origin.x));origin.y=max(visible.minY,min(visible.maxY-size.height,origin.y))
        setFrame(NSRect(origin:origin,size:size),animate:!forceLayout)
        if let edge=attachedEdge { attach(to:edge) }
        updateLabels();surface.layoutSubtreeIfNeeded();flow.invalidateLayout()
        window.makeFirstResponder(value ? collection:card)
    }
    private func pinMenu()->NSMenu {
        let menu=NSMenu(title:"Attach to Edge")
        for edge in FloatShelfEdge.allCases {
            let item=NSMenuItem(title:L10n.text(edge.rawValue.capitalized),action:#selector(pinChoice),keyEquivalent:"");item.target=self;item.representedObject=edge.rawValue;item.state=attachedEdge==edge ? .on:.off;menu.addItem(item)
        }
        menu.addItem(.separator());let detach=NSMenuItem(title:L10n.text("Detach"),action:#selector(pinChoice),keyEquivalent:"");detach.target=self;detach.state=attachedEdge==nil ? .on:.off;menu.addItem(detach);return menu
    }
    @objc private func pinChoice(_ sender:NSMenuItem) { attach(to:(sender.representedObject as? String).flatMap(FloatShelfEdge.init(rawValue:))) }

    // MARK: Files

    func numberOfSections(in collectionView:NSCollectionView)->Int { 1 }
    func collectionView(_ collectionView:NSCollectionView,numberOfItemsInSection section:Int)->Int { items.count }
    func collectionView(_ collectionView:NSCollectionView,itemForRepresentedObjectAt indexPath:IndexPath)->NSCollectionViewItem {
        let item=collectionView.makeItem(withIdentifier:NSUserInterfaceItemIdentifier("FloatFile"),for:indexPath) as! ShelfCollectionItem
        item.configure(url:items[indexPath.item].url);return item
    }
    func collectionView(_ collectionView:NSCollectionView,didSelectItemsAt indexPaths:Set<IndexPath>) { updateLabels();updatePreviewIfVisible() }
    func collectionView(_ collectionView:NSCollectionView,didDeselectItemsAt indexPaths:Set<IndexPath>) { updateLabels();updatePreviewIfVisible() }
    func collectionView(_ collectionView:NSCollectionView,canDragItemsAt indexPaths:Set<IndexPath>,with event:NSEvent)->Bool { !indexPaths.isEmpty }
    func collectionView(_ collectionView:NSCollectionView,pasteboardWriterForItemAt indexPath:IndexPath)->NSPasteboardWriting? { items[indexPath.item].url as NSURL }
    func collectionView(_ collectionView:NSCollectionView,draggingSession session:NSDraggingSession,willBeginAt screenPoint:NSPoint,forItemsAt indexPaths:Set<IndexPath>) {
        draggedIDs=Set(indexPaths.map(\.item).filter{items.indices.contains($0)}.map{items[$0].id})
    }
    func collectionView(_ collectionView:NSCollectionView,draggingSession session:NSDraggingSession,endedAt screenPoint:NSPoint,dragOperation operation:NSDragOperation) { refreshAfterDrag(at:screenPoint,operation:operation) }
    /// Files dropped somewhere outside Float leave it, like taking them off a shelf.
    /// A drag that was cancelled, or dropped back on Float, keeps them.
    private func refreshAfterDrag(at point:NSPoint,operation:NSDragOperation) {
        let selected=Set(selectedIndices.map{items[$0].id}),count=items.count,dragged=draggedIDs;draggedIDs=[]
        let droppedOutside = !operation.isEmpty && !(window?.frame.contains(point) ?? true)
        // The destination may have moved or trashed the dragged files. Only those are checked,
        // so a file on an unmounted volume that was not part of this drag keeps its place and scope.
        let vanished=droppedOutside ? dragged:FloatShelfDrag.vanished(items.map{($0.id,$0.url)},dragged:dragged)
        for item in items where vanished.contains(item.id) { item.releaseScope() }
        items.removeAll{vanished.contains($0.id)}
        reload(preserving:selected)
        if isExpanded,items.count != count { setExpanded(true,forceLayout:true) }
    }

    private func handleKey(_ event:NSEvent)->Bool {
        let command=event.modifierFlags.contains(.command)
        if command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a":setExpanded(true);collection.selectAll(nil);updateLabels();return true
            case "c":if event.modifierFlags.contains(.option) { copyPaths() } else { copyFiles() };return true
            case "v":append(ShelfDropSurface.fileURLs(.general));return true
            case "o":openSelection();return true
            case "r":revealSelection();return true
            default:return false
            }
        }
        if event.keyCode==49 { showQuickLook();return true }
        if event.keyCode==36 || event.keyCode==76 { if isExpanded { openSelection() } else { setExpanded(true) };return true }
        if event.keyCode==51 || event.keyCode==117 { removeSelection();return true }
        // A held Escape is one press: its auto-repeat must not also minimize the panel.
        if event.keyCode==53 { if event.isARepeat { return true };if !collection.selectionIndexPaths.isEmpty { collection.selectionIndexPaths=[];updateLabels() } else { setExpanded(false) };return true }
        guard !event.modifierFlags.contains(.control),!event.modifierFlags.contains(.option),let value=event.characters,!value.isEmpty,value.unicodeScalars.allSatisfy({CharacterSet.alphanumerics.contains($0) || $0==" "}) else { return false }
        let time=ProcessInfo.processInfo.systemUptime,query=Self.typeSelectKey(value)
        if time-lastTypeTime>1 { typeBuffer="" };lastTypeTime=time
        let repeated=typeBuffer==query
        typeBuffer=repeated ? query:typeBuffer+query
        let start=repeated ? (selectedIndices.first ?? -1)+1:0
        for offset in items.indices {
            let index=(start+offset)%items.count
            if Self.typeSelectKey(items[index].url.lastPathComponent).hasPrefix(typeBuffer) {
                let path=IndexPath(item:index,section:0)
                collection.selectionIndexPaths=[path];collection.scrollToItems(at:[path],scrollPosition:.centeredVertically)
                updateLabels();updatePreviewIfVisible();return true
            }
        }
        return !items.isEmpty
    }
    /// Lowercases for type-select. "İ".lowercased() is "i" + COMBINING DOT ABOVE, which would
    /// never match a typed "i"; drop that dot so İ/i match like every other letter pair.
    private static func typeSelectKey(_ text:String)->String { text.lowercased().replacingOccurrences(of:"i\u{307}",with:"i") }

    private func makeContextMenu()->NSMenu {
        let menu=NSMenu(title:"Float");menu.delegate=self
        let commands:[(String,Selector)]=[("Open",#selector(openSelection)),("Quick Look",#selector(showQuickLook)),("Show in Finder",#selector(revealSelection)),("Copy",#selector(copyFiles)),("Copy Path",#selector(copyPaths)),("Share…",#selector(shareSelection)),("Move to…",#selector(moveSelection)),("Remove from Float",#selector(removeSelection))]
        for (title,action) in commands { let item=NSMenuItem(title:L10n.text(title),action:action,keyEquivalent:"");item.target=self;menu.addItem(item) }
        menu.addItem(.separator())
        let add=NSMenuItem(title:L10n.text("Add Files…"),action:#selector(chooseFiles),keyEquivalent:"");add.target=self;menu.addItem(add)
        let clear=NSMenuItem(title:L10n.text("Clear Float"),action:#selector(clearShelf),keyEquivalent:"");clear.target=self;menu.addItem(clear)
        let pin=NSMenuItem(title:L10n.text("Attach to Edge"),action:nil,keyEquivalent:"");pin.submenu=pinMenu();menu.addItem(pin)
        return menu
    }
    func menuWillOpen(_ menu:NSMenu) {}
    func menuDidClose(_ menu:NSMenu) {}
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        if menuItem.action == #selector(chooseFiles) || menuItem.action == #selector(pinChoice) { return true }
        if menuItem.action == #selector(removeSelection) { return !selectedIndices.isEmpty }
        return !items.isEmpty
    }

    // MARK: Actions (the selection, or every file when nothing is selected)

    @objc private func openSelection() {
        for url in actionURLs { if !NSWorkspace.shared.open(url) { showProblem("Could not open \(url.lastPathComponent).") } }
    }
    @objc private func revealSelection() { if !actionURLs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(actionURLs) } }
    @objc private func copyFiles() { NSPasteboard.general.clearContents();NSPasteboard.general.writeObjects(actionURLs.map{$0 as NSURL}) }
    @objc private func copyPaths() { NSPasteboard.general.clearContents();NSPasteboard.general.setString(actionURLs.map(\.path).joined(separator:"\n"),forType:.string) }
    @objc private func sendAirDrop() {
        guard !actionURLs.isEmpty else { return }
        if let service=NSSharingService(named:.sendViaAirDrop),service.canPerform(withItems:actionURLs) { service.perform(withItems:actionURLs) }
        else { showProblem("AirDrop is unavailable on this Mac.") }
    }
    @objc private func shareSelection() {
        guard !actionURLs.isEmpty else { return }
        let anchor:NSView=isExpanded ? (shareButton ?? surface):card
        sharingPicker=NSSharingServicePicker(items:actionURLs);sharingPicker?.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:.minY)
    }
    /// Moves the selected files (or all) to a folder the user chooses. Float keeps them, at their new place.
    @objc private func moveSelection() {
        let targets=selectedURLs.isEmpty ? items.map(\.id):selectedIndices.map { items[$0].id }
        guard !targets.isEmpty,let window else { return }
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.prompt=L10n.text("Move Here")
        panel.beginSheetModal(for:window) { [weak self] response in
            guard response == .OK,let folder=panel.url,let self else { return }
            let urls=self.items.filter { targets.contains($0.id) }.map(\.url)
            if let send=self.onMoveToOtherDisk,!urls.allSatisfy({ OutputFiles.sameDisk($0,folder) }) { send(urls,folder);return }
            if let failure=self.move(targets,to:folder) { self.showProblem(failure.localizedDescription) }
        }
    }
    /// Moves the files to the folder (a taken name gets " 2"), and keeps them in Float at their new place.
    @discardableResult func move(_ ids:[UUID]?=nil,to folder:URL)->Error? {
        var failure:Error?
        for id in ids ?? items.map(\.id) {
            guard let index=items.firstIndex(where:{ $0.id == id }) else { continue }
            let source=items[index].url
            if source.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { continue }
            do { let moved=try OutputFiles.move(source,into:folder);items[index].releaseScope();items[index]=ShelfFile(url:moved) }
            catch { failure=error;break }
        }
        reload();return failure
    }
    /// Points Float at files that a job moved.
    func follow(_ moved:[URL:URL]) {
        // The same file can have two spellings, such as /tmp and /private/tmp.
        func key(_ url:URL)->String { url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path }
        let places=Dictionary(moved.map { (key($0.key),$0.value) },uniquingKeysWith:{ $1 })
        guard items.contains(where:{ places[key($0.url)] != nil }) else { return }
        for index in items.indices { if let url=places[key(items[index].url)] { items[index].releaseScope();items[index]=ShelfFile(url:url) } }
        reload()
    }
    @objc private func chooseFiles() {
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=true;panel.allowsMultipleSelection=true;panel.prompt=L10n.text("Add to Float")
        if panel.runModal() == .OK { append(panel.urls) }
    }
    @objc private func removeSelection() {
        let selected=Set(selectedIndices)
        guard !selected.isEmpty else { return }
        for index in selected { items[index].releaseScope() }
        items=items.enumerated().filter{!selected.contains($0.offset)}.map(\.element);reload();if isExpanded { setExpanded(true,forceLayout:true) }
    }
    @objc private func clearShelf() { for item in items { item.releaseScope() };items=[];reload();if isExpanded { setExpanded(true,forceLayout:true) } }
    @objc private func showQuickLook() {filePreview.show(actionURLs)}
    private func updatePreviewIfVisible() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),let panel=QLPreviewPanel.shared(),panel.isVisible,panel.delegate === self else { return }
        previewItems=actionURLs.map(ShelfPreviewItem.init);panel.reloadData()
        if previewItems.isEmpty { panel.orderOut(nil) }
    }
    override func acceptsPreviewPanelControl(_ panel:QLPreviewPanel!)->Bool { !items.isEmpty }
    override func beginPreviewPanelControl(_ panel:QLPreviewPanel!) { panel.dataSource=self;panel.delegate=self }
    override func endPreviewPanelControl(_ panel:QLPreviewPanel!) { panel.dataSource=nil;panel.delegate=nil }
    func numberOfPreviewItems(in panel:QLPreviewPanel!)->Int { previewItems.count }
    func previewPanel(_ panel:QLPreviewPanel!,previewItemAt index:Int)->QLPreviewItem! { previewItems.indices.contains(index) ? previewItems[index]:nil }
    func previewPanel(_ panel:QLPreviewPanel!,handle event:NSEvent!)->Bool {
        if event.type == .keyDown,event.keyCode==49 { panel.orderOut(nil);return true };return false
    }
}

@MainActor private final class ShelfFile {
    let id=UUID()
    let url:URL
    private var scoped:Bool
    init(url:URL) { self.url=url;scoped=url.startAccessingSecurityScopedResource() }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
    func releaseScope() { if scoped { url.stopAccessingSecurityScopedResource();scoped=false } }
}
private final class ShelfPreviewItem:NSObject,QLPreviewItem {
    let url:URL
    init(_ url:URL) { self.url=url }
    var previewItemURL:URL? { url }
    var previewItemTitle:String? { url.lastPathComponent }
}
private final class ShelfPanel:NSPanel {
    var allowsTucking=false
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect { allowsTucking ? frameRect:super.constrainFrameRect(frameRect,to:screen) }
    var onKey:((NSEvent)->Bool)?
    override func keyDown(with event:NSEvent) { if onKey?(event) != true { super.keyDown(with:event) } }
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { false }
}
/// The panel's glass. While files are dragged over it, an accent border shows they can be dropped.
@MainActor private final class ShelfBackdrop:NSVisualEffectView {
    var highlight=false { didSet { if oldValue != highlight { updateBorder() } } }
    override init(frame frameRect:NSRect) { super.init(frame:frameRect);wantsLayer=true;updateBorder() }
    required init?(coder:NSCoder) { super.init(coder:coder) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance();updateBorder() }
    private func updateBorder() {
        layer?.borderWidth=highlight ? 2.5:0.5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor=(highlight ? NarPalette.gold:NSColor.separatorColor).cgColor
            layer?.backgroundColor=(highlight ? NarPalette.gold.withAlphaComponent(0.08):NSColor.clear).cgColor
        }
    }
}
/// The corner grip: drag it to make Float larger or smaller. The top edge stays in place.
@MainActor private final class ShelfResizeGrip:NSView {
    var onResizeEnded:(()->Void)?
    private var start:(mouse:NSPoint,frame:NSRect)?
    override func resetCursorRects() { addCursorRect(bounds,cursor:NSCursor.crosshair) }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.tertiaryLabelColor.setStroke()
        for i in 0..<3 {
            let path=NSBezierPath();let d=CGFloat(4+i*4)
            path.move(to:NSPoint(x:bounds.maxX-d,y:3));path.line(to:NSPoint(x:bounds.maxX-3,y:d));path.lineWidth=1.2;path.stroke()
        }
    }
    override func mouseDown(with event:NSEvent) { if let window { start=(NSEvent.mouseLocation,window.frame) } }
    override func mouseDragged(with event:NSEvent) {
        guard let window,let start else { return }
        let now=NSEvent.mouseLocation,min=window.minSize
        let width=max(min.width,start.frame.width+now.x-start.mouse.x),height=max(min.height,start.frame.height-(now.y-start.mouse.y))
        window.setFrame(NSRect(x:start.frame.minX,y:start.frame.maxY-height,width:width,height:height),display:true)
    }
    override func mouseUp(with event:NSEvent) { start=nil;onResizeEnded?() }
}
@MainActor private final class ShelfMoveHeader:NSView {
    var onMoveEnded:(()->Void)?
    override func mouseDown(with event:NSEvent) { window?.performDrag(with:event);onMoveEnded?() }
}
@MainActor private final class ShelfDropSurface:NSView {
    var onFilesDropped:(([URL])->Void)?
    var onDropHighlight:((Bool)->Void)?
    /// True for a drag that started in Float itself; dropping it back changes nothing.
    var isOwnDrag:((NSDraggingInfo)->Bool)?
    override init(frame frameRect:NSRect) { super.init(frame:frameRect);registerForDraggedTypes([.fileURL]) }
    required init?(coder:NSCoder) { super.init(coder:coder);registerForDraggedTypes([.fileURL]) }
    static func fileURLs(_ pasteboard:NSPasteboard)->[URL] { (pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? [] }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        let ok = !Self.fileURLs(sender.draggingPasteboard).isEmpty && isOwnDrag?(sender) != true
        onDropHighlight?(ok);return ok ? .copy:[]
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender:NSDraggingInfo?) { onDropHighlight?(false) }
    override func draggingEnded(_ sender:NSDraggingInfo) { onDropHighlight?(false) }
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool { !Self.fileURLs(sender.draggingPasteboard).isEmpty && isOwnDrag?(sender) != true }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool { onDropHighlight?(false);let urls=Self.fileURLs(sender.draggingPasteboard);guard !urls.isEmpty else { return false };onFilesDropped?(urls);return true }
}
/// One column of rows; it never wraps into a second column.
@MainActor private final class ShelfColumnLayout:NSCollectionViewLayout {
    var itemHeight:CGFloat=46
    var minimumLineSpacing:CGFloat=2
    var sectionInset=NSEdgeInsets(top:6,left:8,bottom:6,right:8)
    private var attributes:[NSCollectionViewLayoutAttributes]=[]
    private var contentSize=NSSize.zero
    override func prepare() {
        super.prepare();guard let collectionView else { return }
        let width=max(1,collectionView.bounds.width),count=collectionView.numberOfItems(inSection:0)
        attributes=(0..<count).map { index in
            let value=NSCollectionViewLayoutAttributes(forItemWith:IndexPath(item:index,section:0))
            value.frame=NSRect(x:sectionInset.left,y:sectionInset.top+CGFloat(index)*(itemHeight+minimumLineSpacing),width:max(1,width-sectionInset.left-sectionInset.right),height:itemHeight);return value
        }
        contentSize=NSSize(width:width,height:max(collectionView.bounds.height,sectionInset.top+CGFloat(count)*(itemHeight+minimumLineSpacing)+sectionInset.bottom))
    }
    override var collectionViewContentSize:NSSize { contentSize }
    override func layoutAttributesForElements(in rect:NSRect)->[NSCollectionViewLayoutAttributes] { attributes.filter{$0.frame.intersects(rect)} }
    override func layoutAttributesForItem(at indexPath:IndexPath)->NSCollectionViewLayoutAttributes? { attributes.indices.contains(indexPath.item) ? attributes[indexPath.item]:nil }
    override func shouldInvalidateLayout(forBoundsChange newBounds:NSRect)->Bool { newBounds.size != collectionView?.bounds.size }
}
@MainActor private final class ShelfCollectionView:NSCollectionView {
    var onDoubleClick:(()->Void)?
    var onKey:((NSEvent)->Bool)?
    var contextMenu:(()->NSMenu?)?
    var emptyMessage="" { didSet { needsDisplay=true } }
    override func keyDown(with event:NSEvent) { if onKey?(event) != true { super.keyDown(with:event) } }
    override func mouseDown(with event:NSEvent) {
        let clickedItem=indexPathForItem(at:convert(event.locationInWindow,from:nil)) != nil
        super.mouseDown(with:event);if event.clickCount==2,clickedItem { onDoubleClick?() }
    }
    override func menu(for event:NSEvent)->NSMenu? {
        let point=convert(event.locationInWindow,from:nil)
        if let path=indexPathForItem(at:point),!selectionIndexPaths.contains(path) { selectionIndexPaths=[path] }
        return contextMenu?()
    }
    override func layout() {
        super.layout()
        if let clip=superview as? NSClipView,frame.height<clip.bounds.height { frame.size.height=clip.bounds.height }
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        guard !emptyMessage.isEmpty else { return }
        // A dashed drop zone: it says at a glance what Float is for.
        let area=visibleRect,zone=area.insetBy(dx:14,dy:12)
        let border=NSBezierPath(roundedRect:zone,xRadius:14,yRadius:14);border.lineWidth=1.5;border.setLineDash([6,5],count:2,phase:0)
        NarPalette.gold.withAlphaComponent(0.06).setFill();border.fill()
        NarPalette.gold.withAlphaComponent(0.55).setStroke();border.stroke()
        let symbol=NSImage(systemSymbolName:"tray.and.arrow.down.fill",accessibilityDescription:nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:34,weight:.regular).applying(.init(paletteColors:[NarPalette.gold])))
        symbol?.draw(in:NSRect(x:zone.midX-22,y:zone.midY-50,width:44,height:38),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        (emptyMessage as NSString).draw(in:NSRect(x:zone.minX+12,y:zone.midY-2,width:max(0,zone.width-24),height:22),withAttributes:[.font:NSFont.systemFont(ofSize:15,weight:.semibold),.foregroundColor:NSColor.labelColor,.paragraphStyle:paragraph])
    }
}
/// A file row: thumbnail, name, and size · folder.
@MainActor private final class ShelfCollectionItem:NSCollectionViewItem {
    private let icon=NSImageView()
    private let name=NSTextField(labelWithString:"")
    private let detail=NSTextField(labelWithString:"")
    private var url:URL?
    private var thumbnailRequest:QLThumbnailGenerator.Request?
    override var isSelected:Bool { didSet { updateSelection() } }
    override func loadView() {
        view=NSView();view.wantsLayer=true;view.layer?.cornerRadius=10;view.layer?.borderWidth=1
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.font = .systemFont(ofSize:13,weight:.semibold);name.lineBreakMode = .byTruncatingMiddle
        detail.font = .systemFont(ofSize:11);detail.textColor = .secondaryLabelColor;detail.lineBreakMode = .byTruncatingMiddle
        view.addSubview(icon);view.addSubview(name);view.addSubview(detail)
        view.setAccessibilityElement(true);view.setAccessibilityRole(.button)
    }
    override func viewDidLayout() {
        super.viewDidLayout()
        let h=view.bounds.height
        icon.frame=NSRect(x:8,y:(h-46)/2,width:46,height:46)
        name.frame=NSRect(x:64,y:h/2+1,width:max(0,view.bounds.width-74),height:18)
        detail.frame=NSRect(x:64,y:h/2-17,width:max(0,view.bounds.width-74),height:15)
    }
    func configure(url:URL) {
        _=view;self.url=url
        if let request=thumbnailRequest { QLThumbnailGenerator.shared.cancel(request) }
        name.stringValue=url.lastPathComponent
        let values=try? url.resourceValues(forKeys:[.fileSizeKey,.isDirectoryKey])
        let size=values?.isDirectory == true ? L10n.text("Folder"):values?.fileSize.map { ByteCountFormatter.string(fromByteCount:Int64($0),countStyle:.file) }
        detail.stringValue=[size,url.deletingLastPathComponent().lastPathComponent].compactMap { $0 }.joined(separator:" · ")
        icon.image=NSWorkspace.shared.icon(forFile:url.path)
        view.toolTip=(url.path as NSString).abbreviatingWithTildeInPath;view.setAccessibilityLabel(url.lastPathComponent);view.needsLayout=true;updateSelection()
        let request=QLThumbnailGenerator.Request(fileAt:url,size:NSSize(width:92,height:92),scale:NSScreen.main?.backingScaleFactor ?? 2,representationTypes:.all)
        thumbnailRequest=request
        QLThumbnailGenerator.shared.generateBestRepresentation(for:request) { [weak self] representation,_ in
            DispatchQueue.main.async { guard let self,self.url==url,let representation else { return };self.icon.image=representation.nsImage }
        }
    }
    private func updateSelection() {
        guard isViewLoaded else { return }
        view.layer?.backgroundColor=(isSelected ? NarPalette.gold.withAlphaComponent(0.18):NSColor.clear).cgColor
        view.layer?.borderColor=(isSelected ? NarPalette.gold.withAlphaComponent(0.7):NSColor.clear).cgColor
        view.setAccessibilitySelected(isSelected)
    }
}

/// Starts a drag of all given files, with small thumbnails under the pointer.
@MainActor private func beginFilesDrag(_ urls:[URL],from view:NSView,event:NSEvent,thumbnails:[URL:NSImage],source:NSDraggingSource) {
    let point=view.convert(event.locationInWindow,from:nil)
    let items=urls.enumerated().map { index,url in
        let item=NSDraggingItem(pasteboardWriter:url as NSURL),image=(thumbnails[url] ?? NSWorkspace.shared.icon(forFile:url.path)).copy() as! NSImage;image.size=NSSize(width:42,height:42)
        item.setDraggingFrame(NSRect(x:point.x-21+CGFloat(index%5)*3,y:point.y-21+CGFloat(index%5)*3,width:42,height:42),contents:image);return item
    }
    view.beginDraggingSession(with:items,event:event,source:source)
}

/// The minimized Float: a stack of thumbnails and the count. Click: open. Drag: carry all files.
/// The dots on the right move the card.
@MainActor private final class ShelfCard:NSView,NSDraggingSource {
    var urls:(()->[URL])?
    var onDragBegan:(()->Void)?
    var onDragEnded:((NSPoint,NSDragOperation)->Void)?
    var onClick:(()->Void)?
    var onMoveEnded:(()->Void)?
    var contextMenu:(()->NSMenu?)?
    var fileURLs:[URL]=[] { didSet { if oldValue != fileURLs { loadThumbnails() } } }
    private var thumbnails:[URL:NSImage]=[:]
    private var requests:[QLThumbnailGenerator.Request]=[]
    private var origin=NSPoint.zero
    private var sessionActive=false
    private var moved=false
    static let gripWidth:CGFloat=22
    override var acceptsFirstResponder:Bool { true }
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect);setAccessibilityElement(true);setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.text("Open Float"))
    }
    required init?(coder:NSCoder) { super.init(coder:coder) }
    override func accessibilityPerformPress()->Bool { onClick?();return true }
    override func menu(for event:NSEvent)->NSMenu? { contextMenu?() }
    override func resetCursorRects() { addCursorRect(NSRect(x:bounds.maxX-Self.gripWidth,y:0,width:Self.gripWidth,height:bounds.height),cursor:.openHand) }
    private func loadThumbnails() {
        for request in requests { QLThumbnailGenerator.shared.cancel(request) };requests=[];thumbnails=[:]
        for url in fileURLs.suffix(3) {
            let request=QLThumbnailGenerator.Request(fileAt:url,size:NSSize(width:108,height:108),scale:window?.backingScaleFactor ?? 2,representationTypes:.all)
            requests.append(request)
            QLThumbnailGenerator.shared.generateBestRepresentation(for:request) { [weak self] result,_ in
                DispatchQueue.main.async { guard let self,self.fileURLs.suffix(3).contains(url),let result else { return };self.thumbnails[url]=result.nsImage;self.needsDisplay=true }
            }
        }
        needsDisplay=true
    }
    override func draw(_ dirtyRect:NSRect) {
        let visible=Array(fileURLs.suffix(3)),stackCenter=NSPoint(x:46,y:bounds.midY)
        if visible.isEmpty {
            NSImage(systemSymbolName:"tray.and.arrow.down",accessibilityDescription:nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:22,weight:.light).applying(.init(paletteColors:[.secondaryLabelColor])))?.draw(in:NSRect(x:stackCenter.x-15,y:stackCenter.y-13,width:30,height:26))
        }
        for (index,url) in visible.enumerated() {
            NSGraphicsContext.saveGraphicsState()
            let offset=CGFloat(visible.count-index-1)
            var transform=AffineTransform(translationByX:stackCenter.x,byY:stackCenter.y);transform.rotate(byDegrees:offset * -8);transform.translate(x:-27-offset*2,y:-27-offset*2)
            (transform as NSAffineTransform).concat()
            let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.25);shadow.shadowBlurRadius=2;shadow.shadowOffset=NSSize(width:0,height:-1);shadow.set()
            (thumbnails[url] ?? NSWorkspace.shared.icon(forFile:url.path)).draw(in:NSRect(x:0,y:0,width:54,height:54),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
        }
        let count=fileURLs.count
        let number=NSAttributedString(string:"\(count)",attributes:[.font:NSFont.systemFont(ofSize:26,weight:.bold),.foregroundColor:NSColor.labelColor])
        let word=NSAttributedString(string:L10n.text(count==1 ? "file":"files"),attributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.secondaryLabelColor])
        number.draw(at:NSPoint(x:92,y:bounds.midY-4))
        word.draw(at:NSPoint(x:93,y:bounds.midY-20))
        // Two columns of dots: the move grip.
        NSColor.tertiaryLabelColor.setFill()
        for column in 0..<2 { for row in 0..<3 {
            NSBezierPath(ovalIn:NSRect(x:bounds.maxX-15+CGFloat(column)*5,y:bounds.midY-8+CGFloat(row)*6,width:3,height:3)).fill()
        } }
    }
    override func mouseDown(with event:NSEvent) { origin=convert(event.locationInWindow,from:nil);moved=false }
    override func mouseUp(with event:NSEvent) { if !moved && !sessionActive { onClick?() } }
    override func mouseDragged(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil),values=urls?() ?? []
        guard !sessionActive,hypot(point.x-origin.x,point.y-origin.y)>3 else { return };moved=true
        if origin.x>bounds.maxX-Self.gripWidth || values.isEmpty { window?.performDrag(with:event);onMoveEnded?();return }
        sessionActive=true;onDragBegan?();beginFilesDrag(values,from:self,event:event,thumbnails:thumbnails,source:self)
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation { [.copy,.move,.link] }
    func draggingSession(_ session:NSDraggingSession,endedAt screenPoint:NSPoint,operation:NSDragOperation) { sessionActive=false;onDragEnded?(screenPoint,operation) }
}
