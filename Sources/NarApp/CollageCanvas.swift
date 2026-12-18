import SwiftUI
import AppKit
import NarCore

/// The collage preview you can arrange by hand.
/// Drag a picture to move it inside its cell. Drag the grip (or hold Option and drag) to swap two cells.
/// Pinch to zoom the selected picture. Double-click a picture to center it again.
struct CollageCanvas:View {
    let preview:NSImage?
    /// The pictures in selection order, small enough to draw while you drag.
    let thumbnails:[CGImage]
    @Binding var settings:CollageOptions
    /// The selected picture, as an index into the selection (not a cell), so it stays selected after a swap.
    @Binding var selection:Int?

    private enum Mode { case pan(source:Int,start:CollageImageAdjustment,cell:CGRect),swap(from:Int),idle }
    @State private var mode:Mode?
    /// The picture being moved or zoomed, drawn over the preview until the next preview shows the change.
    @State private var live:(source:Int,adjustment:CollageImageAdjustment)?
    @State private var waitingForPreview=false
    @State private var pointer:CGPoint?
    @State private var hoverCell:Int?
    @State private var lastTap:(cell:Int,time:Date)?
    @State private var pinchStart:CollageImageAdjustment?

    static let grip:CGFloat=26

    var count:Int { thumbnails.count }
    var layout:(size:CGSize,cells:[CGRect])? { count>=2 ? try? ImageEngine.collageCells(count:count,settings:settings) : nil }
    var order:[Int] { settings.cellImages(count:count) }

    var body:some View {
        GeometryReader { geo in
            let frame=fitted(in:geo.size)
            ZStack(alignment:.topLeading) {
                if let preview { Image(nsImage:preview).resizable().interpolation(.high).frame(width:frame.width,height:frame.height).offset(x:frame.minX,y:frame.minY) }
                else { ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity) }
                liveLayer(frame:frame)
                cellOverlay(frame:frame)
                swapGhost(frame:frame)
            }
            .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hoverCell=cell(at:p,frame:frame)
                case .ended: hoverCell=nil
                }
            }
            .gesture(drag(frame:frame))
            .simultaneousGesture(pinch)
        }
        .onChange(of:preview.map(ObjectIdentifier.init)) { _ in if waitingForPreview { waitingForPreview=false;live=nil } }
        .accessibilityElement(children:.contain)
        .accessibilityLabel(L10n.text("Collage layout"))
    }

    // MARK: Geometry

    /// Where the canvas is drawn in the view, in points.
    func fitted(in size:CGSize)->CGRect {
        guard let canvas=layout?.size ?? preview?.size,canvas.width>0,canvas.height>0 else { return CGRect(origin:.zero,size:size) }
        let inset:CGFloat=12,scale=min((size.width-inset*2)/canvas.width,(size.height-inset*2)/canvas.height)
        let w=canvas.width*max(0.01,scale),h=canvas.height*max(0.01,scale)
        return CGRect(x:(size.width-w)/2,y:(size.height-h)/2,width:w,height:h)
    }
    func scale(_ frame:CGRect)->CGFloat { frame.width/max(1,layout?.size.width ?? 1) }
    func toView(_ r:CGRect,_ frame:CGRect)->CGRect { let s=scale(frame);return CGRect(x:frame.minX+r.minX*s,y:frame.minY+r.minY*s,width:r.width*s,height:r.height*s) }
    func cell(at p:CGPoint,frame:CGRect)->Int? { layout?.cells.firstIndex { toView($0,frame).contains(p) } }
    func gripRect(_ cell:CGRect,_ frame:CGRect)->CGRect { let r=toView(cell,frame);return CGRect(x:r.minX+6,y:r.minY+6,width:Self.grip,height:Self.grip) }
    func imageSize(_ source:Int)->CGSize { thumbnails.indices.contains(source) ? CGSize(width:thumbnails[source].width,height:thumbnails[source].height):.init(width:1,height:1) }
    func radius(_ cell:CGRect,_ frame:CGRect)->CGFloat { max(0,min(settings.cornerRadius,min(cell.width,cell.height)/2))*scale(frame) }

    // MARK: Layers

    /// The moving picture, drawn at once so it follows the pointer without waiting for a new preview.
    @ViewBuilder func liveLayer(frame:CGRect)->some View {
        if let live,let layout,let slot=order.firstIndex(of:live.source),layout.cells.indices.contains(slot),thumbnails.indices.contains(live.source) {
            let cell=layout.cells[slot],s=scale(frame)
            let placed=ImageEngine.collagePlacement(imageSize:imageSize(live.source),cell:cell,fit:settings.imageFit,adjustment:live.adjustment)
            let background=Color(cgColor:ImageEngine.color(settings.backgroundColor))
            Canvas { context,_ in
                let clip=Path(roundedRect:toView(cell,frame),cornerRadius:radius(cell,frame),style:.continuous)
                context.clip(to:clip)
                context.fill(clip,with:.color(background))
                let r=CGRect(x:frame.minX+placed.minX*s,y:frame.minY+placed.minY*s,width:placed.width*s,height:placed.height*s)
                context.draw(Image(decorative:thumbnails[live.source],scale:1),in:r)
            }.allowsHitTesting(false)
        }
    }

    @ViewBuilder func cellOverlay(frame:CGRect)->some View {
        if let layout {
            ForEach(Array(layout.cells.enumerated()),id:\.offset) { index,cell in
                let r=toView(cell,frame),source=order.indices.contains(index) ? order[index]:index
                let selected=selection == source,hovered=hoverCell == index,target=swapTarget == index
                let shape=RoundedRectangle(cornerRadius:radius(cell,frame),style:.continuous)
                ZStack(alignment:.topLeading) {
                    if target { shape.fill(Color.nar.opacity(0.28)) }
                    shape.strokeBorder(target || selected ? Color.nar:Color.white.opacity(hovered ? 0.7:0),lineWidth:target || selected ? 3:1.5)
                    if (hovered || selected) && !isSwapping {
                        Image(systemName:"arrow.up.and.down.and.arrow.left.and.right")
                            .font(.system(size:11,weight:.bold)).foregroundStyle(.white)
                            .frame(width:Self.grip,height:Self.grip)
                            .background(.black.opacity(0.55),in:RoundedRectangle(cornerRadius:7,style:.continuous))
                            .padding(6)
                            .help(L10n.text("Drag onto another picture to swap them"))
                    }
                }
                .frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY).allowsHitTesting(false)
            }
        }
    }

    var isSwapping:Bool { if case .swap=mode { return true };return false }
    var swapTarget:Int? {
        guard case .swap(let from)=mode,let pointer,let index=lastFrame.flatMap({ cell(at:pointer,frame:$0) }),index != from else { return nil }
        return index
    }
    @State private var lastFrame:CGRect?

    @ViewBuilder func swapGhost(frame:CGRect)->some View {
        if case .swap(let from)=mode,let pointer,order.indices.contains(from),thumbnails.indices.contains(order[from]) {
            let thumb=thumbnails[order[from]],side:CGFloat=84,aspect=CGFloat(thumb.width)/CGFloat(max(1,thumb.height))
            let w=aspect>=1 ? side:side*aspect,h=aspect>=1 ? side/aspect:side
            Image(decorative:thumb,scale:1).resizable().frame(width:w,height:h)
                .clipShape(RoundedRectangle(cornerRadius:8,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(.white,lineWidth:2))
                .shadow(radius:8).opacity(0.9)
                .offset(x:pointer.x-w/2,y:pointer.y-h/2).allowsHitTesting(false)
        }
    }

    // MARK: Gestures

    func drag(frame:CGRect)->some Gesture {
        DragGesture(minimumDistance:0).onChanged { value in
            pointer=value.location;lastFrame=frame
            if mode == nil { begin(at:value.startLocation,frame:frame) }
            guard case .pan(let source,let start,let cell)=mode else { return }
            let s=scale(frame),dx=value.translation.width/s,dy=value.translation.height/s
            let placed=ImageEngine.collagePlacement(imageSize:imageSize(source),cell:cell,fit:settings.imageFit,adjustment:start)
            var next=start
            // The picture follows the pointer: its offset is (cell − picture) × focus.
            let roomX=cell.width-placed.width,roomY=cell.height-placed.height
            if abs(roomX)>0.5 { next.focus.x=max(0,min(1,start.focus.x+dx/roomX)) }
            if abs(roomY)>0.5 { next.focus.y=max(0,min(1,start.focus.y+dy/roomY)) }
            live=(source,next);waitingForPreview=false
        }.onEnded { value in
            defer { mode=nil;pointer=nil }
            let moved=hypot(value.translation.width,value.translation.height)>2
            switch mode {
            case .pan(let source,_,_):
                if moved,let live { commit(live.adjustment,for:source) }
                else {
                    live=nil
                    let slot=order.firstIndex(of:source) ?? -1
                    if let last=lastTap,last.cell == slot,Date().timeIntervalSince(last.time)<0.35 { commit(.init(focus:.init(x:0.5,y:0.5),zoom:settings.adjustment(forImage:source).zoom),for:source);lastTap=nil }
                    else { lastTap=(slot,Date()) }
                }
            case .swap(let from):
                if let to=cell(at:value.location,frame:frame),to != from {
                    var cells=order;cells.swapAt(from,to);settings.imageOrder=cells
                }
            default:break
            }
        }
    }

    func begin(at p:CGPoint,frame:CGRect) {
        guard let layout,let index=cell(at:p,frame:frame),order.indices.contains(index) else { mode = .idle;return }
        let source=order[index]
        selection=source
        if NSEvent.modifierFlags.contains(.option) || gripRect(layout.cells[index],frame).contains(p) { mode = .swap(from:index);live=nil;return }
        mode = .pan(source:source,start:settings.adjustment(forImage:source),cell:layout.cells[index])
    }

    var pinch:some Gesture {
        MagnificationGesture().onChanged { value in
            guard let source=selection ?? hoverCell.flatMap({ order.indices.contains($0) ? order[$0]:nil }) else { return }
            if pinchStart == nil { pinchStart=settings.adjustment(forImage:source);selection=source }
            guard var next=pinchStart else { return }
            next.zoom=min(CollageImageAdjustment.zoomRange.upperBound,max(CollageImageAdjustment.zoomRange.lowerBound,next.zoom*Double(value)))
            live=(source,next);waitingForPreview=false
        }.onEnded { _ in
            if let live { commit(live.adjustment,for:live.source) }
            pinchStart=nil
        }
    }

    func commit(_ adjustment:CollageImageAdjustment,for source:Int) {
        guard adjustment != settings.adjustment(forImage:source) else { live=nil;return }
        live=(source,adjustment);waitingForPreview=true
        settings.setAdjustment(adjustment,forImage:source)
    }
}

extension CollageCanvas {
    /// A copy small enough to draw while dragging, and to render the preview quickly.
    nonisolated static func thumbnail(_ url:URL,maxPixels:Int=2048) throws -> CGImage {
        if let source=CGImageSourceCreateWithURL(url as CFURL,nil),
           let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxPixels] as CFDictionary) { return image }
        return try ImageEngine.load(url)
    }
}
