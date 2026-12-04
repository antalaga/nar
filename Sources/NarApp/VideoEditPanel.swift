import SwiftUI
import AppKit
import AVFoundation
import NarCore

/// The parts of Edit Video. One is open at a time, and it decides what a drag on the video does.
enum VideoSection:String,CaseIterable,Identifiable {
    case trim,crop,adjust,markup,text,redact,speed,sound
    var id:String { rawValue }
    var title:String {
        switch self { case .trim:return "Trim";case .crop:return "Crop";case .adjust:return "Adjust";case .markup:return "Mark up";case .text:return "Text";case .redact:return "Redact";case .speed:return "Speed";case .sound:return "Sound" }
    }
    var symbol:String {
        switch self { case .trim:return "scissors";case .crop:return "crop";case .adjust:return "slider.horizontal.3";case .markup:return "pencil.tip.crop.circle";case .text:return "textformat";case .redact:return "eye.slash";case .speed:return "speedometer";case .sound:return "speaker.wave.2" }
    }
    /// The section a single-video tool opens in Edit Video.
    static func forTool(_ tool:ToolKind)->VideoSection? {
        switch tool { case .trimVideo:return .trim;case .cropVideo:return .crop;case .redactVideo:return .redact;case .changeVideoSpeed:return .speed;default:return nil }
    }
}

extension ToolEditor {
    var videoEditor:Bool { tool == .editVideo }
    /// Crop and Redact need the picture as recorded. The other parts show the video turned as it will be saved.
    var videoShowsTurn:Bool { videoEditor && ![.crop,.redact,.text,.markup].contains(videoSection ?? .trim) }
    var videoEdited:Bool {
        let end=options.end ?? duration
        return options.start>0.001 || end<duration-0.001 || (options.fadeIn ?? 0)>0 || (options.fadeOut ?? 0)>0
            || !fullCrop || options.rotation%360 != 0 || options.flipHorizontal || abs(options.speed-1)>0.0001
            || !options.videoRedactions.isEmpty || options.videoTexts.contains { !$0.text.trimmingCharacters(in:.whitespaces).isEmpty } || options.removeAudio == true
            || abs((options.volume ?? 1)-1)>0.001 || !options.videoMarks.isEmpty || !(options.videoLook?.isNeutral ?? true)
    }
    var previewSettings:VideoPreviewSettings {
        VideoPreviewSettings(redactions:videoEditor || tool == .redactVideo ? options.videoRedactions:[],mode:options.redactionMode == "black" ? "solid":options.redactionMode,
                             strength:options.redactionStrength,color:options.backgroundColor,texts:videoEditor && videoSection != .text ? options.videoTexts:[],
                             videoSize:CGSize(width:imageSize.width,height:imageSize.height),look:videoEditor ? options.videoLook:nil,
                             // While marking up or writing text, the marks or texts are drawn over the video,
                             // so the preview leaves them out and the video itself does not change.
                             marks:videoEditor && videoSection != .markup ? options.videoMarks:[])
    }
    /// Shows hidden areas and text on the playing video, with their real look.
    func applyLivePreview() async {
        guard videoEditor || tool == .redactVideo,readyToApply,!processedPlayback,let item=player?.currentItem else { return }
        let settings=previewSettings,generation=editorGeneration
        try? await Task.sleep(nanoseconds:150_000_000)
        guard !Task.isCancelled else { return }
        if settings.isEmpty { item.videoComposition=nil;refreshFrame();return }
        guard let composition=try? await VideoPreviewComposer.composition(for:item.asset,settings:settings),!Task.isCancelled,generation==editorGeneration,player?.currentItem === item else { return }
        item.videoComposition=composition
        refreshFrame()
    }
    /// A paused player shows the new look only after it draws the frame again.
    func refreshFrame() { if !isPlaying { seek(playhead) } }

    func openVideoSection(_ next:VideoSection?) {
        if videoSection == .crop,next != .crop,fullCrop { options.crop=nil }
        endVideoText()
        canvasSelection=nil;selectedText=nil
        videoSection=next
        if next == .crop,options.crop == nil { aspect="Free";setCrop(EditRect(x:0,y:0,width:imageSize.width,height:imageSize.height)) }
    }
    func videoSummary(_ part:VideoSection)->String {
        switch part {
        case .trim:
            let end=options.end ?? duration
            return options.start>0.001 || end<duration-0.001 ? timeLabel(max(0,end-options.start)):""
        case .crop: return fullCrop ? "":"\(Int(options.crop?.width ?? 0)) × \(Int(options.crop?.height ?? 0))"
        case .text: let n=options.videoTexts.count;return n == 0 ? "":n == 1 ? "1 text":"\(n) texts"
        case .adjust: return options.videoLook?.isNeutral ?? true ? "":"On"
        case .markup: let n=options.videoMarks.count;return n == 0 ? "":n == 1 ? "1 mark":"\(n) marks"
        case .redact: let n=options.videoRedactions.count;return n == 0 ? "":n == 1 ? "1 area":"\(n) areas"
        case .speed: return abs(options.speed-1)<0.0001 ? "":"\(options.speed.formatted(.number.precision(.fractionLength(0...2))))×"
        case .sound: return options.removeAudio == true ? "Off":abs((options.volume ?? 1)-1)>0.001 ? "\(Int(((options.volume ?? 1)*100).rounded()))%":""
        }
    }
    func videoSectionHeader(_ part:VideoSection)->some View {
        let open=videoSection == part,summary=videoSummary(part)
        return Button { withAnimation(NarMotion.enabled ? .easeOut(duration:0.16):nil) { openVideoSection(open ? nil:part) } } label:{
            HStack(spacing:10) {
                Image(systemName:part.symbol).font(.system(size:13,weight:.medium)).frame(width:20).foregroundStyle(open ? NarPalette.goldInk:Color.secondary)
                LText(part.title).font(.system(size:13,weight:open ? .semibold:.medium))
                Spacer()
                if !summary.isEmpty { LText(summary).font(.system(size:11).monospacedDigit()).foregroundStyle(open ? NarPalette.goldInk:Color.secondary) }
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180:0))
            }.padding(.vertical,11).padding(.horizontal,12).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(open ? .isSelected:[])
    }
    var videoEditControls:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:8) {
                PaletteButton(label:options.removeAudio == true ? "Turn the sound on":"Remove the sound",symbol:options.removeAudio == true ? "speaker.slash.fill":"speaker.wave.2",selected:options.removeAudio == true) { options.removeAudio=options.removeAudio == true ? nil:true }.frame(width:40)
                Spacer()
                PaletteButton(label:"Turn left",symbol:"rotate.left",selected:false) { turnVideo(by:-90) }.frame(width:40)
                PaletteButton(label:"Turn right",symbol:"rotate.right",selected:false) { turnVideo(by:90) }.frame(width:40)
                PaletteButton(label:"Flip",symbol:"arrow.left.and.right.righttriangle.left.righttriangle.right",selected:options.flipHorizontal) { options.flipHorizontal.toggle() }.frame(width:40)
            }
            VStack(spacing:0) {
                ForEach(Array(VideoSection.allCases.enumerated()),id:\.element) { index,part in
                    if index>0 { Divider() }
                    videoSectionHeader(part)
                    if videoSection == part { videoSectionContent(part).padding(.horizontal,12).padding(.top,4).padding(.bottom,18) }
                }
            }.background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
        }
    }
    @ViewBuilder func videoSectionContent(_ part:VideoSection)->some View {
        switch part {
        case .trim: trimVideoControls
        case .crop: cropControls
        case .text: textControls
        case .adjust: videoAdjustControls
        case .markup: videoMarkControls
        case .redact: VStack(alignment:.leading,spacing:24) { redactionControls;videoAreaList }
        case .speed: speedControls
        case .sound:
            VStack(alignment:.leading,spacing:16) {
                ChipRow(options:[(false,"Keep the sound"),(true,"Remove the sound")],selection:Binding(get:{ options.removeAudio == true },set:{ options.removeAudio=$0 ? true:nil }),minimumWidth:120)
                if options.removeAudio != true {
                    HStack(spacing:12) {
                        LText("Volume").font(.system(size:12))
                        Spacer()
                        Button { setVolume((options.volume ?? 1)-0.1) } label:{ Image(systemName:"minus").frame(width:18) }.disabled((options.volume ?? 1) <= 0.001).help(L10n.text("Quieter")).accessibilityLabel(L10n.text("Quieter"))
                        Text(Int(((options.volume ?? 1)*100).rounded()),format:.percent).font(.system(size:15,weight:.semibold).monospacedDigit()).frame(minWidth:54)
                        Button { setVolume((options.volume ?? 1)+0.1) } label:{ Image(systemName:"plus").frame(width:18) }.disabled((options.volume ?? 1) >= 1.999).help(L10n.text("Louder")).accessibilityLabel(L10n.text("Louder"))
                    }
                    if (options.volume ?? 1)>1.001 { LText("The preview plays at 100%. The saved video is louder.").font(.system(size:11)).foregroundStyle(.secondary) }
                }
            }
        }
    }

    /// Sets the sound level from 0% to 200% in steps of 10%. The player can only play up to 100%.
    func setVolume(_ value:Double) {
        let level=min(2,max(0,(value*10).rounded()/10))
        options.volume=abs(level-1)<0.001 ? nil:level
        player?.volume=Float(min(1,level))
    }
    func applySoundToPlayer() { player?.isMuted=videoEditor && options.removeAudio == true;player?.volume=Float(min(1,options.volume ?? 1)) }

    // MARK: Adjust

    func look<T>(_ key:WritableKeyPath<VideoLook,T>)->Binding<T> {
        Binding(get:{ (options.videoLook ?? VideoLook())[keyPath:key] },set:{ var value=options.videoLook ?? VideoLook();value[keyPath:key]=$0;options.videoLook=value.isNeutral ? nil:value })
    }
    /// Auto: Nar looks at a few frames and sets the light and color.
    func autoVideoLook() {
        guard let url=input else { return }
        let generation=editorGeneration,length=duration
        Task {
            let auto=await Task.detached { ImageEngine.autoVideoLook(url,duration:length) }.value
            guard generation==editorGeneration else { return }
            var value=options.videoLook ?? VideoLook()
            value.exposure=auto.exposure;value.contrast=auto.contrast;value.saturation=auto.saturation;value.warmth=auto.warmth
            options.videoLook=value.isNeutral ? nil:value
        }
    }
    var videoAdjustControls:some View {
        VStack(alignment:.leading,spacing:20) {
            Button { autoVideoLook() } label:{ Label { LText("Auto") } icon:{ Image(systemName:"wand.and.stars") } }
                .buttonStyle(NarButtonStyle(.secondary)).help(L10n.text("Let Nar fix the light and color"))
                .accessibilityIdentifier("VideoAdjustAuto")
            PanelSection(title:"Light") {
                slider("Exposure",value:look(\.exposure),range:-2...2,unit:"EV")
                slider("Contrast",value:relative(look(\.contrast)),range:-0.8...0.8)
            }
            PanelSection(title:"Color") {
                slider("Saturation",value:relative(look(\.saturation)),range:-1...1)
                slider("Warmth",value:look(\.warmth),range:-1...1)
            }
            PanelSection(title:"Detail") {
                slider("Sharpen",value:look(\.sharpen),range:0...2)
                slider("Vignette",value:look(\.vignette),range:0...2)
            }
        }
    }

    // MARK: Mark up

    static let videoMarkTools:[(kind:ImageAnnotationKind,label:String,symbol:String)]=[
        (.arrow,"Arrow","arrow.up.right"),(.line,"Line","line.diagonal"),(.rectangle,"Box","rectangle"),(.ellipse,"Circle","circle"),
        (.freehand,"Pen","scribble"),(.highlight,"Highlighter","highlighter"),(.number,"Step number","1.circle")
    ]
    var selectedVideoMark:Int? { if case .annotation(let i)=canvasSelection,options.videoMarks.indices.contains(i) { return i };return nil }
    var videoMarkStyle:ImageAnnotation {
        var a=ImageAnnotation(kind:annotationKind,rect:.init(x:0,y:0,width:0,height:0));a.color=hex(annotationColor);a.number=options.videoMarks.count+1
        // Lines scale with the video, so a mark looks the same on a phone video and on 4K.
        a.strokeWidth=annotationStroke*videoMarkScale;return a
    }
    var visibleMarks:Set<Int> { Set(options.videoMarks.indices.filter { i in let m=options.videoMarks[i];return (playhead >= m.start && playhead < (m.end ?? duration)) || selectedVideoMark == i }) }
    func addVideoMark(_ rect:EditRect,_ points:[ImagePoint]) {
        guard let draft=AnnotationDrawing.draft(style:videoMarkStyle,points:points) else { return }
        options.videoMarks.append(VideoMark(mark:draft,start:max(0,min(playhead,duration-0.5)),end:min(duration,playhead+4)))
        canvasSelection = .annotation(options.videoMarks.count-1)
    }
    func placeVideoMark(at point:CGPoint) {
        guard annotationKind == .number else { return }
        var mark=videoMarkStyle;let side=min(min(imageSize.width,imageSize.height),videoNumberSide*annotationStroke/3)
        mark.rect=EditRect(x:max(0,min(imageSize.width-side,point.x-side/2)),y:max(0,min(imageSize.height-side,point.y-side/2)),width:side,height:side)
        options.videoMarks.append(VideoMark(mark:mark,start:max(0,min(playhead,duration-0.5)),end:min(duration,playhead+4)))
        canvasSelection = .annotation(options.videoMarks.count-1)
    }
    var videoMarkOverlay:some View {
        ImageEditPreview(image:nil,imageSize:CGSize(width:imageSize.width*pixelAspect,height:imageSize.height),crop:nil,redactions:[],annotations:options.videoMarks.map(\.mark),
            onStroke:addVideoMark,onMoveAnnotation:{ i,r,points in guard options.videoMarks.indices.contains(i) else { return };options.videoMarks[i].mark.rect=r;options.videoMarks[i].mark.points=points },
            annotationStyle:videoMarkStyle,annotationSource:Self.blankSource(for:imageSize),liveAnnotations:true,visibleAnnotations:visibleMarks,selection:$canvasSelection,
            dimOutside:!fullCrop ? options.crop:nil,onPlace:placeVideoMark,catchesEvents:false) { _ in }
    }
    /// A clear picture the size of the video. Marks are placed from the picture's height, so it must match the video.
    static var blanks:[String:CGImage]=[:]
    static func blankSource(for size:CGSize)->CGImage? {
        let key="\(Int(size.width))x\(Int(size.height))"
        if let cached=blanks[key] { return cached }
        guard size.width>=1,size.height>=1,let image=CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() else { return nil }
        blanks=[key:image];return image
    }
    var videoMarkColor:Binding<Color> {
        Binding(get:{ selectedVideoMark.map { Color(cgColor:ImageEngine.color(options.videoMarks[$0].mark.color)) } ?? annotationColor },
                set:{ annotationColor=$0;if let i=selectedVideoMark { options.videoMarks[i].mark.color=hex($0) } })
    }
    /// Line width relative to the video, as the next mark uses it.
    var videoMarkScale:Double { max(1,min(imageSize.width,imageSize.height)/400) }
    var videoNumberSide:Double { max(24,min(imageSize.width,imageSize.height)*0.06) }
    /// The Size control: it changes the selected mark at once, and the size of the next mark.
    /// A step number has no line, so its circle grows or shrinks around its center.
    var videoMarkSize:Binding<Double> {
        Binding(get:{
            guard let i=selectedVideoMark else { return annotationStroke }
            let mark=options.videoMarks[i].mark
            return mark.kind == .number ? min(mark.rect.width,mark.rect.height)/videoNumberSide*3:mark.strokeWidth/videoMarkScale
        },set:{ value in
            annotationStroke=value
            guard let i=selectedVideoMark else { return }
            var mark=options.videoMarks[i].mark
            if mark.kind == .number {
                let side=min(min(imageSize.width,imageSize.height),videoNumberSide*value/3),r=mark.rect
                mark.rect=EditRect(x:max(0,min(imageSize.width-side,r.x+r.width/2-side/2)),y:max(0,min(imageSize.height-side,r.y+r.height/2-side/2)),width:side,height:side)
            } else { mark.strokeWidth=value*videoMarkScale }
            options.videoMarks[i].mark=mark
        })
    }
    var videoMarkControls:some View {
        VStack(alignment:.leading,spacing:20) {
            PanelSection(title:"Tool") {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:4),spacing:6) {
                    ForEach(Self.videoMarkTools,id:\.label) { item in
                        PaletteButton(label:item.label,symbol:item.symbol,selected:selectedVideoMark == nil && annotationKind == item.kind) { annotationKind=item.kind;canvasSelection=nil }
                    }
                }
            }
            PanelSection(title:"Color") {
                HStack(spacing:2) {
                    ForEach(Self.markColors,id:\.self) { value in
                        Swatch(label:value,selected:hex(videoMarkColor.wrappedValue) == value,action:{ videoMarkColor.wrappedValue=Color(cgColor:ImageEngine.color(value)) }) { Color(cgColor:ImageEngine.color(value)) }
                    }
                }
            }
            if annotationKind != .number || selectedVideoMark != nil {
                PanelSection(title:"Size") { slider("Size",value:videoMarkSize,range:1...20,reset:3) }
            }
            if !options.videoMarks.isEmpty {
                PanelSection(title:"Marks",trailing:"\(options.videoMarks.count)") {
                    ForEach(Array(options.videoMarks.enumerated()),id:\.offset) { index,mark in
                        let selected=selectedVideoMark == index
                        HStack(spacing:6) {
                            Image(systemName:Self.videoMarkTools.first { $0.kind == mark.mark.kind }?.symbol ?? "pencil").frame(width:18)
                            Text(verbatim:"\(timeLabel(mark.start)) – \(timeLabel(mark.end ?? duration))").font(.system(size:11).monospacedDigit())
                            Spacer(minLength:4)
                            Button { options.videoMarks[index].start=min(playhead,(mark.end ?? duration)-0.1) } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start at the playhead"))
                            Button { options.videoMarks[index].end=max(playhead,mark.start+0.1) } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End at the playhead"))
                            Button { options.videoMarks.remove(at:index);canvasSelection=nil } label:{ Image(systemName:"trash") }.help(L10n.text("Remove this mark"))
                        }.buttonStyle(NarButtonStyle(.quiet,compact:true)).padding(.horizontal,8).padding(.vertical,4)
                            .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                            .background(selected ? Color.nar.opacity(0.14):NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                            .contentShape(Rectangle()).onTapGesture { canvasSelection = .annotation(index);seek(mark.start) }
                    }
                }
            }
        }
    }

    // MARK: Text

    static let textColors=["#FFFFFF","#1C1C1E","#FFCC00","#FF3B30","#0A84FF","#34C759"]
    var selectedTextIndex:Int? { selectedText.flatMap { options.videoTexts.indices.contains($0) ? $0:nil } }
    func addText() {
        var text=VideoText(text:"",start:max(0,min(playhead,duration-0.5)),end:min(duration,max(playhead,0)+4))
        if let last=options.videoTexts.last { text.color=last.color;text.box=last.box;text.size=last.size;text.font=last.font }
        options.videoTexts.append(text);selectedText=options.videoTexts.count-1
        // Type the new text right on the video.
        editingVideoText=options.videoTexts.count-1
    }
    /// Typing ends. A text left empty is removed.
    func endVideoText() {
        guard let index=editingVideoText else { return }
        editingVideoText=nil
        guard options.videoTexts.indices.contains(index),options.videoTexts[index].text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        options.videoTexts.remove(at:index);selectedText=nil
    }
    func textValue<T>(_ key:WritableKeyPath<VideoText,T>,_ index:Int)->Binding<T> {
        Binding(get:{ options.videoTexts.indices.contains(index) ? options.videoTexts[index][keyPath:key]:VideoText(text:"")[keyPath:key] },
                set:{ if options.videoTexts.indices.contains(index) { options.videoTexts[index][keyPath:key]=$0 } })
    }
    var textControls:some View {
        VStack(alignment:.leading,spacing:20) {
            Button { addText() } label:{ Label { LText("Add text") } icon:{ Image(systemName:"plus") } }.buttonStyle(NarButtonStyle(.secondary))
            if !options.videoTexts.isEmpty {
                VStack(spacing:6) {
                    ForEach(Array(options.videoTexts.enumerated()),id:\.offset) { index,text in
                        let selected=selectedTextIndex == index
                        HStack(spacing:8) {
                            Text(verbatim:text.text.isEmpty ? " ":text.text).font(.system(size:12,weight:.medium)).lineLimit(1)
                            Spacer(minLength:4)
                            Text(verbatim:"\(timeLabel(text.start)) – \(timeLabel(text.end ?? duration))").font(.system(size:10).monospacedDigit()).foregroundStyle(.secondary)
                        }.padding(.horizontal,10).padding(.vertical,7)
                            .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                            .background(selected ? Color.nar.opacity(0.14):NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                            .contentShape(Rectangle())
                            .onTapGesture { selectedText=index;seek(text.start) }
                    }
                }
            }
            if let index=selectedTextIndex {
                PanelSection(title:"Selected text") {
                    LText("Double-click the text on the video to change it.").font(.system(size:11)).foregroundStyle(.secondary)
                    Picker("Font",selection:textValue(\.font,index)) { ForEach(VideoTextRenderer.fonts,id:\.id) { font in Text(verbatim:font.name).tag(font.id) } }.labelsHidden()
                    slider("Size",value:Binding(get:{ textValue(\.size,index).wrappedValue*100 },set:{ textValue(\.size,index).wrappedValue=$0/100 }),range:2...20,unit:"%",reset:6)
                    HStack(spacing:2) {
                        ForEach(Self.textColors,id:\.self) { value in
                            Swatch(label:value,selected:textValue(\.color,index).wrappedValue.uppercased() == value,action:{ textValue(\.color,index).wrappedValue=value }) { Color(cgColor:ImageEngine.color(value)) }
                        }
                    }
                    Toggle(isOn:textValue(\.box,index)) { LText("Dark box behind the text") }.toggleStyle(.checkbox)
                    HStack(spacing:6) {
                        Text(verbatim:"\(timeLabel(options.videoTexts[index].start)) – \(timeLabel(options.videoTexts[index].end ?? duration))").font(.system(size:11).monospacedDigit())
                        Spacer()
                        Button { options.videoTexts[index].start=min(playhead,(options.videoTexts[index].end ?? duration)-0.1) } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start at the playhead"))
                        Button { options.videoTexts[index].end=max(playhead,options.videoTexts[index].start+0.1) } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End at the playhead"))
                        Button { options.videoTexts.remove(at:index);selectedText=nil } label:{ Image(systemName:"trash") }.help(L10n.text("Remove this text"))
                    }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                }
            }
        }
    }
    /// Frames around the text on the video. Drag one to move its text.
    func textOverlay(fit:CGFloat,origin:CGPoint)->some View {
        ZStack(alignment:.topLeading) {
            ForEach(Array(options.videoTexts.enumerated()),id:\.offset) { index,text in
                let shownNow=playhead >= text.start && playhead < (text.end ?? duration)
                if shownNow || selectedTextIndex == index {
                    let size=VideoTextRenderer.size(text,videoHeight:imageSize.height)
                    let corner=VideoTextRenderer.origin(text,imageSize:size,videoSize:imageSize)
                    let selected=selectedTextIndex == index
                    if editingVideoText == index {
                        let fontSize=VideoTextRenderer.fontSize(text,videoHeight:imageSize.height)
                        let width=max(size.width,fontSize*5),height=max(size.height,fontSize*1.6)
                        let x=max(0,min(imageSize.width-width,text.x*imageSize.width-width/2)),y=max(0,min(imageSize.height-height,text.y*imageSize.height-height/2))
                        InlineTextEditor(text:textValue(\.text,index),font:Font(VideoTextRenderer.font(text,size:fontSize*fit) as CTFont),
                                         color:Color(cgColor:ImageEngine.color(text.color)),centered:true) { endVideoText() }
                            .padding(.horizontal,4)
                            .frame(width:width*fit,height:height*fit)
                            .background(text.box ? Color.black.opacity(0.55):Color.black.opacity(0.001),in:RoundedRectangle(cornerRadius:fontSize*0.3*fit))
                            .overlay(RoundedRectangle(cornerRadius:fontSize*0.3*fit).strokeBorder(Color.nar,lineWidth:2))
                            .offset(x:origin.x+x*fit,y:origin.y+y*fit)
                    } else {
                    if let picture=VideoTextRenderer.image(text,videoHeight:imageSize.height) {
                        Image(decorative:picture,scale:1).resizable()
                            .frame(width:max(8,size.width*fit),height:max(8,size.height*fit))
                            .offset(x:origin.x+corner.x*fit,y:origin.y+corner.y*fit).allowsHitTesting(false)
                    }
                    Rectangle().strokeBorder(selected ? Color.nar:Color.white.opacity(0.7),style:StrokeStyle(lineWidth:selected ? 2:1,dash:selected ? []:[4,3]))
                        .background(Color.white.opacity(0.001))
                        .frame(width:max(8,size.width*fit),height:max(8,size.height*fit))
                        .offset(x:origin.x+corner.x*fit,y:origin.y+corner.y*fit)
                        .gesture(DragGesture(minimumDistance:0).onChanged { value in
                            selectedText=index
                            if textDragStart == nil { textDragStart=CGPoint(x:text.x,y:text.y) }
                            guard let start=textDragStart,options.videoTexts.indices.contains(index) else { return }
                            options.videoTexts[index].x=min(1,max(0,start.x+value.translation.width/fit/max(1,imageSize.width)))
                            options.videoTexts[index].y=min(1,max(0,start.y+value.translation.height/fit/max(1,imageSize.height)))
                        }.onEnded { _ in textDragStart=nil })
                        .simultaneousGesture(TapGesture(count:2).onEnded { selectedText=index;editingVideoText=index })
                        .help(L10n.text("Drag to move the text. Double-click to type."))
                    }
                }
            }
        }
    }
}
