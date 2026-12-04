import SwiftUI
import AppKit
import NarCore

/// The parts of Edit Photo. One is open at a time, and it decides what a drag on the photo does.
enum PhotoSection:String,CaseIterable,Identifiable {
    case crop,size,adjust,markup,redact,background
    var id:String { rawValue }
    var title:String {
        switch self { case .adjust:return "Adjust";case .crop:return "Crop";case .markup:return "Mark up";case .redact:return "Redact";case .background:return "Background";case .size:return "Resize" }
    }
    var symbol:String {
        switch self { case .adjust:return "slider.horizontal.3";case .crop:return "crop";case .markup:return "pencil.tip.crop.circle";case .redact:return "eye.slash";case .background:return "photo.artframe";case .size:return "arrow.up.left.and.arrow.down.right" }
    }
    /// The section a single-photo tool opens in Edit Photo.
    static func forTool(_ tool:ToolKind)->PhotoSection? {
        switch tool { case .cropImage:return .crop;case .annotateImage:return .markup;case .redactImage:return .redact;case .frameImage:return .background;default:return nil }
    }
    /// The photo parts the live preview shows. Marks and the crop are drawn over the photo while you change them.
    var stages:ImageEngine.PhotoStages {
        switch self {
        case .crop,.redact: return [.redact,.annotate]
        case .markup: return [.redact]
        default: return [.redact,.annotate,.crop,.background]
        }
    }
    var interactive:Bool { [.crop,.markup,.redact].contains(self) }
}

extension ToolEditor {
    /// Crop, Mark up, Redact and Add BG open Edit Photo at their section when one photo is selected.
    static func editorTool(for tool:ToolKind,inputs:[URL])->(tool:ToolKind,section:PhotoSection?,videoSection:VideoSection?,audioSection:AudioSection?) {
        if let section=PhotoSection.forTool(tool),inputs.count == 1,inputs.first.map({ FileCategory.detect($0) == .image }) == true { return (.editImage,section,nil,nil) }
        // Trim, Volume, Mono or stereo and Mute parts open Edit Audio at their part when one sound file is selected.
        if let part=AudioSection.forTool(tool),inputs.count == 1,inputs.first.map({ FileCategory.detect($0) == .audio }) == true { return (.editAudio,nil,nil,part) }
        // Trim, Crop, Redact and Speed open Edit Video at their part when one video is selected.
        if let part=VideoSection.forTool(tool),inputs.count == 1,inputs.first.map({ FileCategory.detect($0) == .video }) == true { return (.editVideo,nil,part,nil) }
        return (tool,nil,nil,nil)
    }
    var photoEditor:Bool { tool == .editImage }
    var activeSection:PhotoSection? { photoEditor ? section:nil }
    /// The photo's size after rotation: the space where the crop, hidden areas and marks live.
    var workSize:CGSize {
        guard photoEditor else { return imageSize }
        return ((abs(options.rotation)/90)%2) == 1 ? CGSize(width:imageSize.height,height:imageSize.width):imageSize
    }
    var fullCrop:Bool {
        guard let crop=options.crop else { return true }
        return crop.x == 0 && crop.y == 0 && Int(crop.width) == Int(workSize.width) && Int(crop.height) == Int(workSize.height)
    }
    /// The preview stages without the parts drawn live, so dragging a mark does not render the photo again.
    var renderKey:Data {
        var o=options
        if let section=activeSection {
            let stages=section.stages
            if !stages.contains(.crop) { o.crop=nil }
            if !stages.contains(.annotate) { o.imageAnnotations=[] }
            if !stages.contains(.background) { o.imageFrame=nil }
            o.width=nil;o.height=nil
        }
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        var data=(try? encoder.encode(o)) ?? Data()
        data.append(contentsOf:((activeSection?.rawValue ?? "")+inputs.map(\.path).joined(separator:"\0")).utf8)
        return data
    }

    /// No crop: the whole photo is kept, at its natural size.
    func clearCrop() {
        options.crop=nil;width=naturalSize.width;height=naturalSize.height
    }
    func openSection(_ next:PhotoSection?) {
        if section == .crop,next != .crop,fullCrop { options.crop=nil }
        canvasSelection=nil
        section=next
        // Nothing is selected at first: you drag on the photo to choose the area to keep.
        if next == .crop,fullCrop { aspect="Free";clearCrop() }
        if next == .crop { previewZoom=1 }
    }

    // MARK: Rotation keeps marks in place

    func transformMarks(_ map:(ImagePoint)->ImagePoint) {
        func rect(_ r:EditRect)->EditRect {
            let a=map(ImagePoint(x:r.x,y:r.y)),b=map(ImagePoint(x:r.x+r.width,y:r.y+r.height))
            return EditRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y))
        }
        if let crop=options.crop { options.crop=rect(crop) }
        options.redactions=options.redactions.map(rect)
        options.imageAnnotations=options.imageAnnotations.map { mark in
            var mark=mark;mark.rect=rect(mark.rect);mark.points=mark.points.map(map);mark.sourceRect=mark.sourceRect.map(rect);return mark
        }
    }
    func rotatePhoto(by degrees:Int) {
        let w=workSize.width,h=workSize.height
        // Clockwise: the top left corner goes to the top right.
        transformMarks(degrees>0 ? { ImagePoint(x:h-$0.y,y:$0.x) }:{ ImagePoint(x:$0.y,y:w-$0.x) })
        options.rotation=((options.rotation+degrees)%360+360)%360
        swap(&width,&height)
        if let turned=Self.flippedRatios[aspect] ?? Self.flippedRatios.first(where:{ $0.value == aspect })?.key { aspect=turned }
    }
    /// Flips the photo as you see it, left to right, whatever its rotation.
    func flipPhoto() {
        let w=workSize.width
        transformMarks { ImagePoint(x:w-$0.x,y:$0.y) }
        options.flipHorizontal.toggle()
        options.rotation=(360-options.rotation%360)%360
    }

    // MARK: Undo

    /// Records the last settled state once the controls rest, so one Undo reverts one change.
    func recordHistory() async {
        guard photoEditor,readyToApply else { return }
        try? await Task.sleep(nanoseconds:450_000_000)
        guard !Task.isCancelled else { return }
        let now=options
        if let stable=stableOptions,encoded(stable) != encoded(now) {
            history.append(stable)
            if history.count>60 { history.removeFirst() }
        }
        stableOptions=now
    }
    func encoded(_ value:OperationOptions)->Data { let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys;return (try? encoder.encode(value)) ?? Data() }
    func undoEdit() {
        guard let last=history.popLast() else { return }
        options=last;stableOptions=last;canvasSelection=nil
        let size=naturalSize;width=last.width ?? size.width;height=last.height ?? size.height
    }

    // MARK: Selected mark

    var selectedMark:Int? { if case .annotation(let i)=canvasSelection,options.imageAnnotations.indices.contains(i) { return i };return nil }
    var selectedArea:Int? { if case .redaction(let i)=canvasSelection,options.redactions.indices.contains(i) { return i };return nil }
    /// A control that changes the selected mark, and the style of the next one.
    func markValue<T>(_ key:WritableKeyPath<ImageAnnotation,T>,default value:Binding<T>)->Binding<T> {
        Binding(get:{ selectedMark.map { options.imageAnnotations[$0][keyPath:key] } ?? value.wrappedValue },
                set:{ value.wrappedValue=$0;if let i=selectedMark { options.imageAnnotations[i][keyPath:key]=$0 } })
    }
    /// Mark sizes follow the photo: the Size slider means the same on a small screenshot and on a 48 MP photo.
    var markScale:Double { max(0.25,min(workSize.width,workSize.height)/400) }
    /// The Size control: a size relative to the photo. On the selected mark it changes that mark,
    /// and a text or speech bubble box grows or shrinks with its text.
    func scaledMarkSize(_ key:WritableKeyPath<ImageAnnotation,Double>,default value:Binding<Double>)->Binding<Double> {
        Binding(get:{ selectedMark.map { options.imageAnnotations[$0][keyPath:key]/markScale } ?? value.wrappedValue },
                set:{ newValue in
                    value.wrappedValue=newValue
                    guard let i=selectedMark else { return }
                    var mark=options.imageAnnotations[i]
                    let old=mark[keyPath:key],new=newValue*markScale
                    mark[keyPath:key]=new
                    if key == \ImageAnnotation.fontSize,[.text,.callout].contains(mark.kind),old>0 {
                        let ratio=new/old,size=workSize,r=mark.rect
                        let w=min(size.width,r.width*ratio),h=min(size.height,r.height*ratio)
                        let x=max(0,min(size.width-w,r.x+r.width/2-w/2)),y=max(0,min(size.height-h,r.y+r.height/2-h/2))
                        mark.rect=EditRect(x:x,y:y,width:w,height:h)
                    }
                    options.imageAnnotations[i]=mark
                })
    }
    var markColor:Binding<Color> {
        Binding(get:{ selectedMark.map { Color(cgColor:ImageEngine.color(options.imageAnnotations[$0].color)) } ?? annotationColor },
                set:{ annotationColor=$0;if let i=selectedMark { options.imageAnnotations[i].color=hex($0) } })
    }
    var markKind:ImageAnnotationKind { selectedMark.map { options.imageAnnotations[$0].kind } ?? annotationKind }
    func deleteSelection() {
        if category == .video,let i=selectedArea { removeArea(i);return }
        if videoEditor,let i=selectedVideoMark { options.videoMarks.remove(at:i);canvasSelection=nil;return }
        if let i=selectedMark { options.imageAnnotations.remove(at:i) }
        else if let i=selectedArea { options.redactions.remove(at:i) }
        canvasSelection=nil
    }
    /// A click with the text, number or speech bubble tool puts one there.
    func placeMark(at point:CGPoint) {
        let size=workSize,scale=max(0.5,min(size.width,size.height)/1000)
        var mark=annotationStyle
        let box:CGSize
        switch mark.kind {
        case .number: let side=max(24,40*scale);box=CGSize(width:side,height:side)
        case .callout: box=CGSize(width:max(120,mark.fontSize*CGFloat(max(4,mark.text.count))*0.62+40),height:mark.fontSize*2.6)
        default: box=CGSize(width:mark.fontSize*CGFloat(max(2,mark.text.count))*0.62+16,height:mark.fontSize*1.5)
        }
        let typed=mark.kind != .number
        if mark.kind != .number { mark.text="" }
        let x=max(0,min(size.width-box.width,point.x-box.width/2)),y=max(0,min(size.height-box.height,point.y-box.height/2))
        mark.rect=EditRect(x:x,y:y,width:min(box.width,size.width),height:min(box.height,size.height));mark.points=[]
        options.imageAnnotations.append(mark);canvasSelection = .annotation(options.imageAnnotations.count-1)
        // A new text or speech bubble opens for typing right on the picture.
        if typed { editingMarkText=options.imageAnnotations.count-1 }
    }
    /// Typing on the picture: the box grows with the text.
    func setMarkText(_ index:Int,_ text:String) {
        guard options.imageAnnotations.indices.contains(index) else { return }
        var mark=options.imageAnnotations[index];mark.text=text
        let lines=text.components(separatedBy:"\n"),longest=CGFloat(lines.map(\.count).max() ?? 0),rows=CGFloat(max(1,lines.count))
        let size=workSize,box:CGSize
        if mark.kind == .callout { box=CGSize(width:max(120,mark.fontSize*max(4,longest)*0.62+40),height:mark.fontSize*(1.3*rows+1.3)) }
        else { box=CGSize(width:mark.fontSize*max(2,longest)*0.62+16,height:mark.fontSize*1.5*rows) }
        let w=min(size.width,box.width),h=min(size.height,box.height)
        mark.rect=EditRect(x:max(0,min(size.width-w,mark.rect.x)),y:max(0,min(size.height-h,mark.rect.y)),width:w,height:h)
        options.imageAnnotations[index]=mark
    }
    /// Typing ends. A text mark left empty is removed.
    func endMarkText() {
        guard let index=editingMarkText else { return }
        editingMarkText=nil
        guard options.imageAnnotations.indices.contains(index) else { return }
        let mark=options.imageAnnotations[index]
        if mark.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            if mark.kind == .text { options.imageAnnotations.remove(at:index);canvasSelection=nil }
        } else { annotationText=mark.text }
    }

    // MARK: Panel

    func sectionSummary(_ part:PhotoSection)->String {
        switch part {
        case .adjust:
            let changed=Mirror(reflecting:options.imageAdjustments).children.count-Mirror(reflecting:options.imageAdjustments).children.filter { child in
                Mirror(reflecting:ImageAdjustments()).children.first { $0.label == child.label }.map { "\($0.value)" == "\(child.value)" } ?? true
            }.count
            return changed == 0 ? "":changed == 1 ? "1 change":"\(changed) changes"
        case .crop: return fullCrop ? "":"\(Int(options.crop?.width ?? 0)) × \(Int(options.crop?.height ?? 0))"
        case .markup: let n=options.imageAnnotations.count;return n == 0 ? "":n == 1 ? "1 mark":"\(n) marks"
        case .redact: let n=options.redactions.count;return n == 0 ? "":n == 1 ? "1 area":"\(n) areas"
        case .background: return options.imageFrame == nil ? "":options.imageFrame?.removeBackground == true ? "Subject only":"On"
        case .size: return resized ? "\(width) × \(height)":""
        }
    }
    func sectionHeader(_ part:PhotoSection)->some View {
        let open=section == part,summary=sectionSummary(part)
        return Button { withAnimation(NarMotion.enabled ? .easeOut(duration:0.16):nil) { openSection(open ? nil:part) } } label:{
            HStack(spacing:10) {
                Image(systemName:part.symbol).font(.system(size:13,weight:.medium)).frame(width:20).foregroundStyle(open ? NarPalette.goldInk:Color.secondary)
                LText(part.title).font(.system(size:13,weight:open ? .semibold:.medium))
                Spacer()
                if !summary.isEmpty { LText(summary).font(.system(size:11).monospacedDigit()).foregroundStyle(open ? NarPalette.goldInk:Color.secondary) }
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180:0))
            }.padding(.vertical,11).padding(.horizontal,12).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(open ? .isSelected:[]).accessibilityHint(L10n.text(open ? "Close":"Open"))
    }
    var photoControls:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:8) {
                Button { autoEnhance() } label:{ Label { LText("Auto") } icon:{ Image(systemName:"wand.and.stars") } }.buttonStyle(NarButtonStyle(.secondary)).help(L10n.text("Let Nar fix the light and color"))
                Spacer()
                PaletteButton(label:"Rotate left",symbol:"rotate.left",selected:false) { rotatePhoto(by:-90) }.frame(width:40)
                PaletteButton(label:"Rotate right",symbol:"rotate.right",selected:false) { rotatePhoto(by:90) }.frame(width:40)
                PaletteButton(label:"Flip",symbol:"arrow.left.and.right.righttriangle.left.righttriangle.right",selected:options.flipHorizontal) { flipPhoto() }.frame(width:40)
            }
            VStack(spacing:0) {
                ForEach(Array(PhotoSection.allCases.enumerated()),id:\.element) { index,part in
                    if index>0 { Divider() }
                    sectionHeader(part)
                    if section == part {
                        sectionContent(part).padding(.horizontal,12).padding(.top,4).padding(.bottom,18)
                    }
                }
            }.background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
        }
    }
    @ViewBuilder func sectionContent(_ part:PhotoSection)->some View {
        switch part {
        case .adjust: adjustControls
        case .crop: cropControls
        case .markup: annotationControls
        case .redact: redactionControls
        case .background: frameControls
        case .size: sizeControls
        }
    }
    var sizeControls:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                number("W",value:resizeBinding(width:true))
                number("H",value:resizeBinding(width:false))
            }
            Toggle(isOn:Binding(get:{ keepRatio },set:{ value in keepRatio=value;if value { height=max(1,Int((Double(width)*Double(naturalSize.height)/Double(max(1,naturalSize.width))).rounded())) } })) { LText("Keep ratio") }.toggleStyle(.checkbox)
            HStack {
                ForEach([("4×",4.0),("2×",2.0),("50%",0.5),("25%",0.25)],id:\.0) { item in
                    Button { width=max(1,Int(Double(naturalSize.width)*item.1));height=max(1,Int(Double(naturalSize.height)*item.1)) } label:{ Text(verbatim:item.0) }
                        // Very large results run out of memory, so an enlargement stops at 16,000 pixels.
                        .disabled(Double(max(naturalSize.width,naturalSize.height))*item.1>16000).help(L10n.text(item.1>1 ? "Enlarge with sharp detail":"Make smaller"))
                }
                if resized { Button { width=naturalSize.width;height=naturalSize.height } label:{ LText("Original size") } }
            }
        }
    }
}
