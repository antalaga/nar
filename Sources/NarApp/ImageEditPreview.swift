import SwiftUI
import AppKit
import NarCore

/// What is selected on the photo: a mark or a hidden area. The panel edits it, and Delete removes it.
enum CanvasSelection:Equatable { case annotation(Int),redaction(Int) }

/// The photo with everything you can change on it: the crop frame, hidden areas and marks.
/// Scroll or pinch to move and zoom. Hold Space and drag to move the photo in any mode.
struct ImageEditPreview:View {
    let image:NSImage?
    let imageSize:CGSize
    let crop:EditRect?
    let redactions:[EditRect]
    let annotations:[ImageAnnotation]
    var redactionColor:Color = .black
    var activeRedactions:Set<Int>? = nil
    var zoom:Binding<CGFloat> = .constant(1)
    var onStroke:((EditRect,[ImagePoint])->Void)? = nil
    var onMoveAnnotation:((Int,EditRect,[ImagePoint])->Void)? = nil
    var onMoveRedaction:((Int,EditRect)->Void)? = nil
    var onMoveCrop:((EditRect)->Void)? = nil
    var cropEnabled=false
    var cropAspectRatio:CGFloat? = nil
    var onCropInteraction:((Bool)->Void)? = nil
    /// The active drawing tool. Set only while marking up the photo.
    var annotationStyle:ImageAnnotation? = nil
    var annotationSource:CGImage? = nil
    /// Draws the marks over the photo, so moving one follows the pointer at once.
    var liveAnnotations=false
    /// Only these marks are drawn and can be picked; nil means all. Video marks show only at their times.
    var visibleAnnotations:Set<Int>?=nil
    var selection:Binding<CanvasSelection?> = .constant(nil)
    /// Darkens the photo outside this area: the crop, while other parts are edited.
    var dimOutside:EditRect? = nil
    /// Dragging moves the photo when nothing else uses the drag.
    var panByDrag=false
    /// A click on an empty place with the text, number or speech bubble tool.
    var onPlace:((CGPoint)->Void)? = nil
    /// Off for offscreen renders, which cannot draw a native view.
    var catchesEvents=true
    let onRect:(EditRect)->Void

    enum Grip:Equatable { case move,box(Handle),endpoint(Int) }
    enum DragTarget { case crop(Handle?),annotation(Int,Grip),redaction(Int,Handle?),new,pan(CGSize),ignored }
    @State private var target:DragTarget?
    @State private var startingRect:EditRect?
    @State private var startingPoints:[ImagePoint]=[]
    @State private var stroke:[ImagePoint]=[]
    @State private var dragRect:EditRect?
    @State private var pan=CGSize.zero
    @State private var pendingPan:CGSize?
    @State private var lastZoom:CGFloat=1
    @State private var viewSize=CGSize(width:1,height:1)
    @State private var spaceHeld=false
    @AppStorage("appLanguage") private var language="en"
    typealias Handle=CropSelectionGeometry.Handle

    var markingUp:Bool { annotationStyle != nil }
    func fit(_ view:CGSize)->CGFloat { min(view.width/max(1,imageSize.width),view.height/max(1,imageSize.height)) }
    func clamp(_ p:CGSize,size:CGSize,view:CGSize)->CGSize {
        let mx=max(0,(size.width-view.width)/2),my=max(0,(size.height-view.height)/2)
        return CGSize(width:min(mx,max(-mx,p.width)),height:min(my,max(-my,p.height)))
    }
    var body:some View {
        GeometryReader { geo in
            let ratio=fit(geo.size)*zoom.wrappedValue
            let size=CGSize(width:imageSize.width*ratio,height:imageSize.height*ratio)
            let shift=clamp(pan,size:size,view:geo.size)
            let origin=CGPoint(x:(geo.size.width-size.width)/2+shift.width,y:(geo.size.height-size.height)/2+shift.height)
            ZStack(alignment:.topLeading) {
                if let image { Image(nsImage:image).resizable().frame(width:size.width,height:size.height).offset(x:origin.x,y:origin.y) }
                if let dimOutside {
                    Path { path in
                        path.addRect(CGRect(origin:origin,size:size))
                        path.addRect(CGRect(x:origin.x+dimOutside.x*ratio,y:origin.y+dimOutside.y*ratio,width:dimOutside.width*ratio,height:dimOutside.height*ratio))
                    }.fill(Color.black.opacity(0.55),style:FillStyle(eoFill:true)).allowsHitTesting(false)
                }
                if let selection=cropEnabled ? (dragRect ?? crop):crop {
                    if cropEnabled {
                        Path { path in
                            path.addRect(CGRect(origin:origin,size:size))
                            path.addRect(CGRect(x:origin.x+selection.x*ratio,y:origin.y+selection.y*ratio,width:selection.width*ratio,height:selection.height*ratio))
                        }.fill(Color.black.opacity(0.5),style:FillStyle(eoFill:true)).allowsHitTesting(false)
                    }
                    rectangle(selection,ratio:ratio,origin:origin,color:.nar,fill:false,handles:true)
                }
                ForEach(Array(redactions.enumerated()),id:\.offset) { i,r in
                    let active=activeRedactions?.contains(i) ?? true
                    rectangle(r,ratio:ratio,origin:origin,color:active ? redactionColor:.nar,fill:active,handles:true,emphasis:self.selection.wrappedValue == .redaction(i))
                }
                if liveAnnotations,let source=annotationSource {
                    ForEach(Array(annotations.enumerated()),id:\.offset) { index,mark in
                        if visibleAnnotations?.contains(index) ?? true { AnnotationDraftOverlay(draft:mark,source:source,imageSize:imageSize,origin:origin,ratio:ratio) }
                    }
                }
                if markingUp,case .annotation(let index)=selection.wrappedValue,annotations.indices.contains(index) { selectionOutline(annotations[index],ratio:ratio,origin:origin) }
                if let dragRect,!cropEnabled,annotationStyle==nil { rectangle(dragRect,ratio:ratio,origin:origin,color:.nar,fill:false,handles:false) }
                if case .new=target,let style=annotationStyle,let source=annotationSource,
                   let draft=AnnotationDrawing.draft(style:style,points:stroke) {
                    if draft.kind == .image { rectangle(draft.rect,ratio:ratio,origin:origin,color:.nar,fill:false,handles:false) }
                    else { AnnotationDraftOverlay(draft:draft,source:source,imageSize:imageSize,origin:origin,ratio:ratio) }
                }
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { value in
                    updateDrag(value,origin:origin,ratio:ratio,size:size,view:geo.size)
                }.onEnded { value in
                    updateDrag(value,origin:origin,ratio:ratio,size:size,view:geo.size)
                    finishDrag(value,origin:origin,ratio:ratio)
                }).accessibilityLabel(cropEnabled ? "Crop selection canvas":annotationStyle != nil ? "Annotation canvas":"Image editing canvas")
                    .accessibilityValue(cropEnabled ? AppLocalization.text(crop.map{ "X \(Int($0.x)), Y \(Int($0.y)), width \(Int($0.width)), height \(Int($0.height))" } ?? "No crop selected",language:language):annotationCanvasValue)
                    .help(cropEnabled ? "Drag to select. Drag inside to move. Hold Shift to lock aspect ratio. Return saves a cropped copy.":"")
            }.clipped()
            .background(catchesEvents ? CanvasEventCatcher(onScroll:{ delta,command,location in scrolled(delta,command:command,at:location) },onMagnify:{ factor,location in zoom(by:factor,at:location) },onSpace:{ spaceHeld=$0 }):nil)
            .onAppear { viewSize=geo.size;lastZoom=zoom.wrappedValue }
            .onChange(of:geo.size) { viewSize=$0 }
        }
        .onChange(of:zoom.wrappedValue) { value in
            if let pendingPan { pan=pendingPan;self.pendingPan=nil }
            else if value <= 1 { pan = .zero }
            else { pan=CGSize(width:pan.width*value/max(0.01,lastZoom),height:pan.height*value/max(0.01,lastZoom)) }
            lastZoom=value
        }
        .onChange(of:annotationStyle?.kind) { _ in cancelDrag() }
        .onChange(of:imageSize) { _ in pan = .zero }
    }
    var annotationCanvasValue:String {
        guard let annotationStyle else { return "" }
        let count=annotations.count==1 ? "1 annotation":"\(annotations.count) annotations"
        var parts=[annotationStyle.kind.rawValue.capitalized,count]
        if case .annotation(let index)=selection.wrappedValue { parts.append("selected \(index+1)") }
        return parts.map{ AppLocalization.text($0,language:language) }.joined(separator:", ")
    }

    // MARK: Moving and zooming the photo

    /// Scrolling moves a zoomed photo. With ⌘ it zooms. Returns false to let the scroll pass.
    func scrolled(_ delta:CGSize,command:Bool,at location:CGPoint)->Bool {
        if command { zoom(by:1+delta.height*0.01,at:location);return true }
        let ratio=fit(viewSize)*zoom.wrappedValue,size=CGSize(width:imageSize.width*ratio,height:imageSize.height*ratio)
        guard size.width>viewSize.width+0.5 || size.height>viewSize.height+0.5 else { return false }
        pan=clamp(CGSize(width:clamp(pan,size:size,view:viewSize).width+delta.width,height:clamp(pan,size:size,view:viewSize).height+delta.height),size:size,view:viewSize)
        return true
    }
    /// Zooms and keeps the point under the pointer in place.
    func zoom(by factor:CGFloat,at location:CGPoint) {
        let old=zoom.wrappedValue,new=min(8,max(0.25,old*factor))
        guard abs(new-old)>0.0001 else { return }
        let base=fit(viewSize),r=base*old,r2=base*new
        let size=CGSize(width:imageSize.width*r,height:imageSize.height*r),size2=CGSize(width:imageSize.width*r2,height:imageSize.height*r2)
        let shift=clamp(pan,size:size,view:viewSize)
        let origin=CGPoint(x:(viewSize.width-size.width)/2+shift.width,y:(viewSize.height-size.height)/2+shift.height)
        let point=CGPoint(x:(location.x-origin.x)/r,y:(location.y-origin.y)/r)
        let origin2=CGPoint(x:location.x-point.x*r2,y:location.y-point.y*r2)
        pendingPan=clamp(CGSize(width:origin2.x-(viewSize.width-size2.width)/2,height:origin2.y-(viewSize.height-size2.height)/2),size:size2,view:viewSize)
        zoom.wrappedValue=new
    }

    // MARK: Dragging

    func cancelDrag() { target=nil;startingRect=nil;startingPoints=[];stroke=[];dragRect=nil }
    func updateDrag(_ value:DragGesture.Value,origin:CGPoint,ratio:CGFloat,size:CGSize,view:CGSize) {
        let start=pixel(value.startLocation,origin:origin,ratio:ratio)
        let point=cropEnabled ? CGPoint(x:(value.location.x-origin.x)/ratio,y:(value.location.y-origin.y)/ratio):pixel(value.location,origin:origin,ratio:ratio)
        if target==nil {
            if spaceHeld || panByDrag { target = .pan(clamp(pan,size:size,view:view));return }
            if (cropEnabled || annotationStyle != nil),!CGRect(origin:origin,size:size).contains(value.startLocation) { target = .ignored;return }
            chooseTarget(start,tolerance:8/max(0.05,ratio));stroke=[ImagePoint(x:start.x,y:start.y)]
            if cropEnabled { onCropInteraction?(true) }
        }
        let locked=NSEvent.modifierFlags.contains(.shift)
        switch target {
        case .pan(let initial):
            pan=clamp(CGSize(width:initial.width+value.translation.width,height:initial.height+value.translation.height),size:size,view:view)
        case .new:
            if cropEnabled {
                let rect=CropSelectionGeometry.selection(from:start,to:point,bounds:imageSize,aspectRatio:cropAspectRatio ?? (locked ? 1:nil))
                dragRect=EditRect(x:rect.minX,y:rect.minY,width:rect.width,height:rect.height)
            } else {
                stroke.append(ImagePoint(x:point.x,y:point.y));dragRect=EditRect(x:min(start.x,point.x),y:min(start.y,point.y),width:abs(point.x-start.x),height:abs(point.y-start.y))
            }
        case .crop(let resize):
            if let r=startingRect {
                let rect=CGRect(x:r.x,y:r.y,width:r.width,height:r.height)
                let updated: CGRect
                if let resize { updated=CropSelectionGeometry.resize(rect,handle:resize,to:point,bounds:imageSize,aspectRatio:cropAspectRatio ?? (locked ? rect.width/max(1,rect.height):nil)) }
                else { updated=CropSelectionGeometry.move(rect,from:start,to:point,bounds:imageSize) }
                onMoveCrop?(EditRect(x:updated.minX,y:updated.minY,width:updated.width,height:updated.height))
            }
        case .redaction(let i,let resize): if let r=startingRect { onMoveRedaction?(i,changed(r,start:start,current:point,resize:resize)) }
        case .annotation(let i,let grip):
            guard let r=startingRect,hypot(value.translation.width,value.translation.height)>2 else { break }
            switch grip {
            case .move:
                let dx=max(-r.x,min(imageSize.width-r.x-r.width,point.x-start.x)),dy=max(-r.y,min(imageSize.height-r.y-r.height,point.y-start.y))
                onMoveAnnotation?(i,EditRect(x:r.x+dx,y:r.y+dy,width:r.width,height:r.height),startingPoints.map { ImagePoint(x:$0.x+dx,y:$0.y+dy) })
            case .box(let handle):
                let updated=changed(r,start:start,current:point,resize:handle)
                let points=startingPoints.map{p in ImagePoint(x:updated.x+(r.width>0 ? (p.x-r.x)/r.width*updated.width:0),y:updated.y+(r.height>0 ? (p.y-r.y)/r.height*updated.height:0))}
                onMoveAnnotation?(i,updated,points)
            case .endpoint(let end):
                var points=startingPoints
                guard points.count>=2 else { break }
                points[end == 0 ? 0:points.count-1]=ImagePoint(x:point.x,y:point.y)
                let xs=points.map(\.x),ys=points.map(\.y)
                onMoveAnnotation?(i,EditRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!),points)
            }
        case .ignored,nil:break
        }
    }
    func finishDrag(_ value:DragGesture.Value,origin:CGPoint,ratio:CGFloat) {
        let clicked=hypot(value.translation.width,value.translation.height)<3
        if case .new=target {
            if clicked {
                if markingUp,let onPlace,let kind=annotationStyle?.kind,[.text,.number,.callout].contains(kind) { onPlace(pixel(value.location,origin:origin,ratio:ratio)) }
                else if !cropEnabled { selection.wrappedValue=nil }
            } else if let rect=dragRect {
                if annotationStyle != nil,let onStroke { onStroke(rect,stroke) }
                else if cropEnabled ? (rect.width>=1 && rect.height>=1):(rect.width>0 && rect.height>0 && (rect.width>1 || rect.height>1)) { onRect(rect) }
            }
        }
        target=nil;startingRect=nil;startingPoints=[];stroke=[];dragRect=nil
        if cropEnabled { onCropInteraction?(false) }
    }
    func pixel(_ p:CGPoint,origin:CGPoint,ratio:CGFloat)->CGPoint { CGPoint(x:max(0,min(imageSize.width,(p.x-origin.x)/ratio)),y:max(0,min(imageSize.height,(p.y-origin.y)/ratio))) }
    func hit(_ r:EditRect,_ point:CGPoint,tolerance:CGFloat)->(Bool,Handle?) {
        let b=CGRect(x:r.x,y:r.y,width:r.width,height:r.height)
        let handle=Handle.allCases.min{hypot(point.x-(b.minX+b.width*$0.x),point.y-(b.minY+b.height*$0.y))<hypot(point.x-(b.minX+b.width*$1.x),point.y-(b.minY+b.height*$1.y))}
        let close=handle.flatMap{h in hypot(point.x-(b.minX+b.width*h.x),point.y-(b.minY+b.height*h.y))<=tolerance ? h:nil}
        return (b.insetBy(dx:-tolerance,dy:-tolerance).contains(point),close)
    }
    static func distance(_ p:CGPoint,_ a:ImagePoint,_ b:ImagePoint)->CGFloat {
        let dx=b.x-a.x,dy=b.y-a.y,length=dx*dx+dy*dy
        let t=length>0 ? max(0,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/length)):0
        return hypot(p.x-(a.x+t*dx),p.y-(a.y+t*dy))
    }
    static func isLinear(_ mark:ImageAnnotation)->Bool { (mark.kind == .line || mark.kind == .arrow) && mark.points.count>=2 }
    /// True when the point is on the mark: on the line itself for lines, arrows and pen strokes.
    func hits(_ mark:ImageAnnotation,_ point:CGPoint,tolerance:CGFloat)->Bool {
        let reach=tolerance+mark.strokeWidth/2
        if Self.isLinear(mark) { return Self.distance(point,mark.points[0],mark.points[mark.points.count-1])<=reach }
        if mark.kind == .freehand,mark.points.count>1 { return zip(mark.points,mark.points.dropFirst()).contains { Self.distance(point,$0,$1)<=reach } }
        return hit(mark.rect,point,tolerance:reach).0
    }
    func grip(_ mark:ImageAnnotation,_ point:CGPoint,tolerance:CGFloat)->Grip? {
        if Self.isLinear(mark) {
            let first=mark.points[0],last=mark.points[mark.points.count-1]
            if hypot(point.x-first.x,point.y-first.y)<=tolerance*1.5 { return .endpoint(0) }
            if hypot(point.x-last.x,point.y-last.y)<=tolerance*1.5 { return .endpoint(1) }
            return nil
        }
        return hit(mark.rect,point,tolerance:tolerance).1.map { .box($0) }
    }
    func chooseTarget(_ point:CGPoint,tolerance:CGFloat) {
        if markingUp {
            // A handle of the selected mark first, then any mark under the pointer, top one first.
            if case .annotation(let i)=selection.wrappedValue,annotations.indices.contains(i),onMoveAnnotation != nil,let grip=grip(annotations[i],point,tolerance:tolerance) {
                target = .annotation(i,grip);startingRect=annotations[i].rect;startingPoints=annotations[i].points;return
            }
            if onMoveAnnotation != nil,let i=annotations.indices.reversed().first(where:{ (visibleAnnotations?.contains($0) ?? true) && hits(annotations[$0],point,tolerance:tolerance) }) {
                selection.wrappedValue = .annotation(i);target = .annotation(i,.move);startingRect=annotations[i].rect;startingPoints=annotations[i].points;return
            }
            selection.wrappedValue=nil;target = .new;return
        }
        for (i,r) in redactions.enumerated().reversed() where onMoveRedaction != nil {
            let h=hit(r,point,tolerance:tolerance)
            if h.0 { target = .redaction(i,h.1);selection.wrappedValue = .redaction(i);startingRect=r;return }
        }
        if onMoveRedaction != nil { selection.wrappedValue=nil }
        if let crop,onMoveCrop != nil { let h=hit(crop,point,tolerance:tolerance);if h.0 { target = .crop(h.1);startingRect=crop;return } }
        target = .new
    }
    func changed(_ rect:EditRect,start:CGPoint,current:CGPoint,resize:Handle?)->EditRect {
        if let resize {
            var left=rect.x,right=rect.x+rect.width,top=rect.y,bottom=rect.y+rect.height
            if resize.x==0 { left=max(0,min(right-1,current.x)) };if resize.x==1 { right=min(imageSize.width,max(left+1,current.x)) }
            if resize.y==0 { top=max(0,min(bottom-1,current.y)) };if resize.y==1 { bottom=min(imageSize.height,max(top+1,current.y)) }
            return EditRect(x:left,y:top,width:right-left,height:bottom-top)
        }
        return EditRect(x:max(0,min(imageSize.width-rect.width,rect.x+current.x-start.x)),y:max(0,min(imageSize.height-rect.height,rect.y+current.y-start.y)),width:rect.width,height:rect.height)
    }

    // MARK: Drawing

    @ViewBuilder func selectionOutline(_ mark:ImageAnnotation,ratio:CGFloat,origin:CGPoint)->some View {
        if Self.isLinear(mark) {
            ForEach(Array([mark.points[0],mark.points[mark.points.count-1]].enumerated()),id:\.offset) { _,p in
                Circle().fill(Color.white).overlay(Circle().stroke(Color.nar,lineWidth:2)).frame(width:11,height:11)
                    .offset(x:origin.x+p.x*ratio-5.5,y:origin.y+p.y*ratio-5.5).allowsHitTesting(false)
            }
        } else {
            let pad=max(3,mark.strokeWidth*ratio/2+3)
            ZStack(alignment:.topLeading) {
                Rectangle().stroke(Color.nar,style:StrokeStyle(lineWidth:1.2,dash:[4,3]))
                ForEach(Handle.allCases,id:\.rawValue) { h in
                    RoundedRectangle(cornerRadius:2).fill(Color.white).overlay(RoundedRectangle(cornerRadius:2).stroke(Color.nar,lineWidth:1.5)).frame(width:8,height:8)
                        .offset(x:(mark.rect.width*ratio+pad*2)*h.x-4,y:(mark.rect.height*ratio+pad*2)*h.y-4)
                }
            }.frame(width:max(1,mark.rect.width*ratio+pad*2),height:max(1,mark.rect.height*ratio+pad*2))
                .offset(x:origin.x+mark.rect.x*ratio-pad,y:origin.y+mark.rect.y*ratio-pad).allowsHitTesting(false)
        }
    }
    func rectangle(_ r:EditRect,ratio:CGFloat,origin:CGPoint,color:Color,fill:Bool,handles:Bool,emphasis:Bool=false)->some View {
        ZStack(alignment:.topLeading) {
            Rectangle().fill(fill ? color:.clear).overlay(Rectangle().stroke(emphasis ? Color.nar:color,lineWidth:emphasis ? 3:1.5))
            if handles { ForEach(Handle.allCases,id:\.rawValue) { h in RoundedRectangle(cornerRadius:2).fill(Color.nar).frame(width:8,height:8).offset(x:r.width*ratio*h.x-4,y:r.height*ratio*h.y-4) } }
        }.frame(width:max(1,r.width*ratio),height:max(1,r.height*ratio)).offset(x:origin.x+r.x*ratio,y:origin.y+r.y*ratio).allowsHitTesting(false)
    }
}

/// Catches scrolling, pinching and the Space key over the photo. It does not take clicks.
struct CanvasEventCatcher:NSViewRepresentable {
    var onScroll:(CGSize,Bool,CGPoint)->Bool
    var onMagnify:(CGFloat,CGPoint)->Void
    var onSpace:(Bool)->Void
    final class CatcherView:NSView {
        var onScroll:((CGSize,Bool,CGPoint)->Bool)?
        var onMagnify:((CGFloat,CGPoint)->Void)?
        var onSpace:((Bool)->Void)?
        private var monitor:Any?
        private var spaceDown=false
        override var isFlipped:Bool { true }
        override func hitTest(_ point:NSPoint)->NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow();stop()
            guard window != nil else { return }
            monitor=NSEvent.addLocalMonitorForEvents(matching:[.scrollWheel,.magnify,.keyDown,.keyUp]) { [weak self] event in self?.handle(event) ?? event }
        }
        func inside(_ event:NSEvent)->CGPoint? {
            guard let window,event.window === window,!isHiddenOrHasHiddenAncestor else { return nil }
            let point=convert(event.locationInWindow,from:nil)
            return bounds.contains(point) ? point:nil
        }
        func handle(_ event:NSEvent)->NSEvent? {
            switch event.type {
            case .scrollWheel:
                guard let point=inside(event) else { return event }
                // A mouse wheel moves in lines; a trackpad in points.
                let scale:CGFloat=event.hasPreciseScrollingDeltas ? 1:12
                let used=onScroll?(CGSize(width:event.scrollingDeltaX*scale,height:event.scrollingDeltaY*scale),event.modifierFlags.contains(.command),point) ?? false
                return used ? nil:event
            case .magnify:
                guard let point=inside(event) else { return event }
                onMagnify?(1+event.magnification,point);return nil
            case .keyDown where event.keyCode == 49 && event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty:
                if spaceDown { return nil }
                guard let window,window.isKeyWindow,let mouse=Optional(window.mouseLocationOutsideOfEventStream),bounds.contains(convert(mouse,from:nil)) else { return event }
                if let text=window.firstResponder as? NSTextView,text.isEditable { return event }
                spaceDown=true;NSCursor.openHand.push();onSpace?(true);return nil
            case .keyUp where event.keyCode == 49:
                guard spaceDown else { return event }
                spaceDown=false;NSCursor.pop();onSpace?(false);return nil
            default: return event
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) };monitor=nil;if spaceDown { spaceDown=false;NSCursor.pop();onSpace?(false) } }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context:Context)->CatcherView { let view=CatcherView();view.setAccessibilityElement(false);update(view);return view }
    func updateNSView(_ view:CatcherView,context:Context) { update(view) }
    func update(_ view:CatcherView) { view.onScroll=onScroll;view.onMagnify=onMagnify;view.onSpace=onSpace }
    static func dismantleNSView(_ view:CatcherView,coordinator:()) { view.stop() }
}
