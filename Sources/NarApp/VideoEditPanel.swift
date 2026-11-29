import SwiftUI
import AppKit
import AVFoundation
import NarCore

/// The parts of Edit Video. One is open at a time, and it decides what a drag on the video does.
enum VideoSection:String,CaseIterable,Identifiable {
    case trim,crop,text,redact,speed,sound
    var id:String { rawValue }
    var title:String {
        switch self { case .trim:return "Trim";case .crop:return "Crop";case .text:return "Text";case .redact:return "Redact";case .speed:return "Speed";case .sound:return "Sound" }
    }
    var symbol:String {
        switch self { case .trim:return "scissors";case .crop:return "crop";case .text:return "textformat";case .redact:return "eye.slash";case .speed:return "speedometer";case .sound:return "speaker.wave.2" }
    }
    /// The section a single-video tool opens in Edit Video.
    static func forTool(_ tool:ToolKind)->VideoSection? {
        switch tool { case .trimVideo:return .trim;case .cropVideo:return .crop;case .redactVideo:return .redact;case .changeVideoSpeed:return .speed;default:return nil }
    }
}

extension ToolEditor {
    var videoEditor:Bool { tool == .editVideo }
    /// Crop and Redact need the picture as recorded. The other parts show the video turned as it will be saved.
    var videoShowsTurn:Bool { videoEditor && ![.crop,.redact,.text].contains(videoSection ?? .trim) }
    var videoEdited:Bool {
        let end=options.end ?? duration
        return options.start>0.001 || end<duration-0.001 || (options.fadeIn ?? 0)>0 || (options.fadeOut ?? 0)>0
            || !fullCrop || options.rotation%360 != 0 || options.flipHorizontal || abs(options.speed-1)>0.0001
            || !options.videoRedactions.isEmpty || options.videoTexts.contains { !$0.text.trimmingCharacters(in:.whitespaces).isEmpty } || options.removeAudio == true
    }
    var previewSettings:VideoPreviewSettings {
        VideoPreviewSettings(redactions:videoEditor || tool == .redactVideo ? options.videoRedactions:[],mode:options.redactionMode == "black" ? "solid":options.redactionMode,
                             strength:options.redactionStrength,color:options.backgroundColor,texts:videoEditor ? options.videoTexts:[],
                             videoSize:CGSize(width:imageSize.width,height:imageSize.height))
    }
    /// Shows hidden areas and text on the playing video, with their real look.
    func applyLivePreview() async {
        guard videoEditor || tool == .redactVideo,readyToApply,!processedPlayback,let item=player?.currentItem else { return }
        let settings=previewSettings,generation=editorGeneration
        try? await Task.sleep(nanoseconds:150_000_000)
        guard !Task.isCancelled else { return }
        if settings.redactions.isEmpty && settings.texts.isEmpty { item.videoComposition=nil;refreshFrame();return }
        guard let composition=try? await VideoPreviewComposer.composition(for:item.asset,settings:settings),!Task.isCancelled,generation==editorGeneration,player?.currentItem === item else { return }
        item.videoComposition=composition
        refreshFrame()
    }
    /// A paused player shows the new look only after it draws the frame again.
    func refreshFrame() { if !isPlaying { seek(playhead) } }

    func openVideoSection(_ next:VideoSection?) {
        if videoSection == .crop,next != .crop,fullCrop { options.crop=nil }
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
        case .redact: let n=options.videoRedactions.count;return n == 0 ? "":n == 1 ? "1 area":"\(n) areas"
        case .speed: return abs(options.speed-1)<0.0001 ? "":"\(options.speed.formatted(.number.precision(.fractionLength(0...2))))×"
        case .sound: return options.removeAudio == true ? "Off":""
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
        case .redact: VStack(alignment:.leading,spacing:24) { redactionControls;videoAreaList }
        case .speed: speedControls
        case .sound:
            ChipRow(options:[(false,"Keep the sound"),(true,"Remove the sound")],selection:Binding(get:{ options.removeAudio == true },set:{ options.removeAudio=$0 ? true:nil }),minimumWidth:120)
        }
    }

    // MARK: Text

    static let textColors=["#FFFFFF","#1C1C1E","#FFCC00","#FF3B30","#0A84FF","#34C759"]
    var selectedTextIndex:Int? { selectedText.flatMap { options.videoTexts.indices.contains($0) ? $0:nil } }
    func addText() {
        var text=VideoText(text:"Your text",start:max(0,min(playhead,duration-0.5)),end:min(duration,max(playhead,0)+4))
        if let last=options.videoTexts.last { text.color=last.color;text.box=last.box;text.size=last.size }
        options.videoTexts.append(text);selectedText=options.videoTexts.count-1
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
                    TextField("Text",text:textValue(\.text,index))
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
                        .help(L10n.text("Drag to move the text"))
                }
            }
        }
    }
}
