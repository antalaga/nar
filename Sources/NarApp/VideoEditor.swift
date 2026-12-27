import SwiftUI
import AppKit
import AVKit
import NarCore

// The video tools share one layout: the video fills the left side, with play controls and a
// frame strip under it. The right side holds the tool's own parts.
extension ToolEditor {

    // MARK: Stage

    /// The video keeps the full height of the pane, less the play bar and the frame strip. Time lanes for
    /// areas, text and marks go below and scroll, so adding them never makes the video smaller.
    var videoPane:some View {
        GeometryReader { geo in
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:12) {
                    videoStage.frame(maxWidth:.infinity).frame(height:max(240,geo.size.height-40-52-68-24-26))
                    transportBar
                    videoTimeline
                    previewCaption
                }.padding(20)
            }
        }
    }
    var turnsVideo:Bool { (tool == .cropVideo || videoEditor) && ((options.rotation%360+360)%360 != 0 || options.flipHorizontal) }
    var stageRotation:Int { (tool == .cropVideo || videoShowsTurn) && !processedPlayback ? (options.rotation%360+360)%360:0 }
    var stageFlip:Bool { (tool == .cropVideo || videoShowsTurn) && !processedPlayback && options.flipHorizontal }
    var videoStage:some View {
        GeometryReader { geo in
            let size=CGSize(width:imageSize.width*pixelAspect,height:imageSize.height)
            let fit=min(geo.size.width/max(1,size.width),geo.size.height/max(1,size.height))
            let origin=CGPoint(x:(geo.size.width-size.width*fit)/2,y:(geo.size.height-size.height*fit)/2)
            ZStack(alignment:.topLeading) {
                Color.black
                if let player {
                    VideoLayerView(player:player,rotation:stageRotation,flip:stageFlip,onTime:updatePlayhead,onPlayback:{isPlaying=$0}).id(ObjectIdentifier(player))
                    if !processedPlayback,stageRotation == 0,!stageFlip {
                        if overlayCrop || overlayAreas { videoOverlay }
                        if videoEditor,videoSection == .text { textOverlay(fit:fit,origin:origin) }
                        if videoEditor,videoSection == .markup { videoMarkOverlay }
                    }
                } else { ProgressView().controlSize(.small).tint(.white).frame(maxWidth:.infinity,maxHeight:.infinity) }
                if processedPlayback {
                    HStack { Spacer();Label { LText("Result") } icon:{ Image(systemName:"checkmark.circle.fill") }.font(.system(size:11,weight:.semibold)).padding(.horizontal,10).padding(.vertical,5).background(.regularMaterial,in:Capsule()).environment(\.colorScheme,.dark) }.padding(12)
                }
            }.frame(width:geo.size.width,height:geo.size.height)
        }.clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
    }
    var overlayCrop:Bool { tool == .cropVideo || (videoEditor && videoSection == .crop) }
    var overlayAreas:Bool { tool == .redactVideo || (videoEditor && videoSection == .redact) }
    /// The crop frame or the hidden areas, drawn over the video in video pixels. The live preview shows
    /// the areas' real effect, so the frames here are outlines only.
    var videoOverlay:some View {
        ImageEditPreview(image:nil,imageSize:CGSize(width:imageSize.width*pixelAspect,height:imageSize.height),
            crop:overlayCrop ? options.crop.map(shown):nil,redactions:overlayAreas ? options.redactions.map(shown):[],annotations:[],
            redactionColor:.nar,activeRedactions:overlayAreas ? []:nil,
            onMoveRedaction:overlayAreas ? { i,r in let r=stored(r);guard options.redactions.indices.contains(i) else { return };options.redactions[i]=r;if options.videoRedactions.indices.contains(i) { options.videoRedactions[i].rect=r } }:nil,
            onMoveCrop:overlayCrop ? { setCrop(stored($0)) }:nil,cropEnabled:overlayCrop,cropAspectRatio:cropAspectRatio,onCropInteraction:cropInteraction,
            selection:$canvasSelection,dimOutside:videoEditor && videoSection == .redact && !fullCrop ? options.crop.map(shown):nil,catchesEvents:false) { rect in
            let rect=stored(rect)
            if overlayCrop { setCrop(rect) } else { addVideoArea(rect) }
        }
    }

    // MARK: Play controls

    var transportBar:some View {
        HStack(spacing:8) {
            Button { seek(max(0,playhead-(category == .audio ? 5:1/frameRate))) } label:{ Image(systemName:category == .audio ? "gobackward.5":"backward.frame.fill").frame(width:22,height:20) }.buttonStyle(NarButtonStyle(.secondary)).help(L10n.text("Previous frame (⇧←)")).accessibilityLabel(L10n.text("Previous frame"))
            Button(action:togglePlayback) { Image(systemName:isPlaying ? "pause.fill":"play.fill").font(.system(size:15)).frame(width:30,height:20) }.buttonStyle(NarButtonStyle(.primary)).help(L10n.text("Play or pause (Space)")).accessibilityLabel(L10n.text(isPlaying ? "Pause":"Play"))
            Button { seek(min(playbackDuration,playhead+(category == .audio ? 5:1/frameRate))) } label:{ Image(systemName:category == .audio ? "goforward.5":"forward.frame.fill").frame(width:22,height:20) }.buttonStyle(NarButtonStyle(.secondary)).help(L10n.text("Next frame (⇧→)")).accessibilityLabel(L10n.text("Next frame"))
            Text(verbatim:"\(timeLabel(playhead)) / \(timeLabel(playbackDuration))").font(.system(size:12,weight:.medium).monospacedDigit()).foregroundStyle(.secondary).padding(.leading,4)
            Spacer(minLength:8)
            transportActions.buttonStyle(NarButtonStyle(.secondary))
        }.zIndex(1)
    }
    @ViewBuilder var transportActions:some View {
        if audioEditor {
            if processedPlayback { Button { playOriginal(play:false) } label:{ LText("Back to editing") } }
            else {
                if audioSection == .trim {
                    Button { markStart() } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start here (I)")).accessibilityLabel(L10n.text("Start here"))
                    Button { markEnd() } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End here (O)")).accessibilityLabel(L10n.text("End here"))
                    Button { playSelectedRange() } label:{ Image(systemName:"play.square") }.help(L10n.text("Play only the part you keep (⇧Space)")).accessibilityLabel(L10n.text("Play part"))
                }
                Button { processedPreview() } label:{ Label { LText(previewBusy ? "Preparing…":"Preview result") } icon:{ Image(systemName:"ear") } }.disabled(previewBusy || !canApply)
            }
        } else if videoEditor {
            if processedPlayback { Button { playOriginal(play:false) } label:{ LText("Back to editing") } }
            else {
                if videoSection == .trim {
                    Button { markStart() } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start here (I)")).accessibilityLabel(L10n.text("Start here"))
                    Button { markEnd() } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End here (O)")).accessibilityLabel(L10n.text("End here"))
                    Button { playSelectedRange() } label:{ Image(systemName:"play.square") }.help(L10n.text("Play only the part you keep (⇧Space)")).accessibilityLabel(L10n.text("Play part"))
                }
                Button { saveFrame() } label:{ Image(systemName:"camera") }.help(L10n.text("Save this frame of the original video as a photo")).accessibilityLabel(L10n.text("Save frame")).disabled(isLoading || duration <= 0)
                if videoSection == .text { Button { addText() } label:{ Label { LText("Add text") } icon:{ Image(systemName:"plus") } } }
                Button { processedPreview() } label:{ Label { LText(previewBusy ? "Preparing…":"Preview result") } icon:{ Image(systemName:"eye") } }.disabled(previewBusy || !canApply)
            }
        } else {
        switch tool {
        case .trimVideo:
            Button { markStart() } label:{ Label { LText("Start here") } icon:{ Image(systemName:"arrow.right.to.line") } }.help(L10n.text("Start at the playhead (I)")).disabled(processedPlayback)
            Button { markEnd() } label:{ Label { LText("End here") } icon:{ Image(systemName:"arrow.left.to.line") } }.help(L10n.text("End at the playhead (O)")).disabled(processedPlayback)
            Button { playSelectedRange() } label:{ Label { LText("Play part") } icon:{ Image(systemName:"play.square") } }.help(L10n.text("Play only the part you keep (⇧Space)"))
        case .splitVideo:
            if processedPlayback { Button { playOriginal(play:false) } label:{ LText("Back to editing") } }
            else { Button { addSplitPoint() } label:{ Label { LText("Split here") } icon:{ Image(systemName:"scissors") } }.disabled(!canAddSplitPoint).help(L10n.text("Split at the playhead (M)")) }
        case .videoSnapshots:
            Button { addSnapshot() } label:{ Label { LText("Add frame") } icon:{ Image(systemName:"plus.viewfinder") } }.help(L10n.text("Add the frame at the playhead (M)"))
        case .redactVideo:
            if processedPlayback { Button { playOriginal(play:false) } label:{ LText("Back to editing") } }
            else { Button { processedPreview() } label:{ Label { LText(previewBusy ? "Preparing…":"Preview result") } icon:{ Image(systemName:"eye") } }.disabled(previewBusy || !canApply) }
        case .cropVideo:
            if processedPlayback { Button { playOriginal(play:false) } label:{ LText("Back to editing") } }
            else { Button { processedPreview() } label:{ Label { LText(previewBusy ? "Preparing…":"Preview result") } icon:{ Image(systemName:"eye") } }.disabled(previewBusy || !canApply) }
        default: EmptyView()
        }
        }
    }

    // MARK: Timeline

    @ViewBuilder var videoTimeline:some View {
        if duration>0,let source=playbackURL ?? input {
            if videoEditor { editVideoTimeline(source:source) } else {
            switch tool {
            case .trimVideo:
                MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:options.start,end:options.end ?? duration)],label:"Keep",source:source,thumbnails:true,onSeek:seek,onChange:{_,range in setTrimRange(range)})
            case .splitVideo where !processedPlayback:
                VideoPointTimeline(source:source,duration:duration,current:playhead,points:options.splitPoints,onSeek:seek,onChange:{i,time in options.equalClips=nil;let lower=i>0 ? options.splitPoints[i-1]+0.05:0.05;let upper=i+1<options.splitPoints.count ? options.splitPoints[i+1]-0.05:duration-0.05;options.splitPoints[i]=min(max(time,lower),max(lower,upper))})
            case .videoSnapshots:
                VideoPointTimeline(source:source,duration:duration,current:playhead,points:options.snapshotTimes,onSeek:seek,onChange:{i,time in options.snapshotTimes[i]=min(max(0,time),duration)})
            case .redactVideo:
                VStack(alignment:.leading,spacing:6) {
                    VideoPointTimeline(source:source,duration:duration,current:playhead,points:[],onSeek:seek,onChange:{_,_ in })
                    if !options.videoRedactions.isEmpty { areaLanes }
                }
            default:
                VideoPointTimeline(source:source,duration:duration,current:playhead,points:[],onSeek:seek,onChange:{_,_ in })
            }
            }
        }
    }
    @ViewBuilder func editVideoTimeline(source:URL)->some View {
        let end=options.end ?? duration
        VStack(alignment:.leading,spacing:6) {
            if [.trim,.speed,.sound,.crop,.adjust].contains(videoSection ?? .trim) {
                MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:options.start,end:end)],label:"Keep",source:source,thumbnails:true,onSeek:seek,onChange:{_,range in setTrimRange(range)})
            } else {
                VideoPointTimeline(source:source,duration:duration,current:playhead,points:[],onSeek:seek,onChange:{_,_ in })
            }
            if videoSection == .redact,!options.videoRedactions.isEmpty { areaLanes }
            if videoSection == .markup,!options.videoMarks.isEmpty {
                    VStack(spacing:4) {
                        ForEach(Array(options.videoMarks.enumerated()),id:\.offset) { i,mark in
                            HStack(spacing:8) {
                                Image(systemName:"pencil.tip").font(.system(size:10)).foregroundStyle(selectedVideoMark == i ? NarPalette.goldInk:Color.secondary).frame(width:18)
                                MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:mark.start,end:mark.end ?? duration)],label:"",onSeek:seek,onChange:{_,range in guard options.videoMarks.indices.contains(i) else { return };options.videoMarks[i].start=range.start;options.videoMarks[i].end=range.end})
                            }.contentShape(Rectangle()).onTapGesture { canvasSelection = .annotation(i) }
                        }
                    }
            }
            if videoSection == .text,!options.videoTexts.isEmpty {
                    VStack(spacing:4) {
                        ForEach(Array(options.videoTexts.enumerated()),id:\.offset) { i,text in
                            HStack(spacing:8) {
                                Image(systemName:"textformat").font(.system(size:10)).foregroundStyle(selectedTextIndex == i ? NarPalette.goldInk:Color.secondary).frame(width:18)
                                MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:text.start,end:text.end ?? duration)],label:text.text,onSeek:seek,onChange:{_,range in guard options.videoTexts.indices.contains(i) else { return };options.videoTexts[i].start=range.start;options.videoTexts[i].end=range.end})
                            }.contentShape(Rectangle()).onTapGesture { selectedText=i }
                        }
                    }
            }
        }
    }
    var areaLanes:some View {
            VStack(spacing:4) {
                ForEach(Array(options.videoRedactions.enumerated()),id:\.offset) { i,area in
                    HStack(spacing:8) {
                        Text(verbatim:"\(i+1)").font(.system(size:10,weight:.bold).monospacedDigit()).foregroundStyle(canvasSelection == .redaction(i) ? NarPalette.goldInk:Color.secondary).frame(width:18)
                        MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:area.start,end:area.end ?? duration)],label:"",onSeek:seek,onChange:{_,range in guard options.videoRedactions.indices.contains(i) else { return };options.videoRedactions[i].start=range.start;options.videoRedactions[i].end=range.end})
                    }.contentShape(Rectangle()).onTapGesture { canvasSelection = .redaction(i) }
                }
            }
    }

    // MARK: Areas

    func addVideoArea(_ rect:EditRect) {
        options.redactions.append(rect)
        options.videoRedactions.append(VideoRedaction(rect:rect,start:0,end:duration))
        canvasSelection = .redaction(options.redactions.count-1)
    }
    /// Removes one area from both lists, so the picture and the times always match.
    func removeArea(_ index:Int) {
        if options.redactions.indices.contains(index) { options.redactions.remove(at:index) }
        if options.videoRedactions.indices.contains(index) { options.videoRedactions.remove(at:index) }
        canvasSelection=nil
    }
    func clearAreas() { options.redactions=[];options.videoRedactions=[];canvasSelection=nil;detectionNote=nil }
    @ViewBuilder var videoAreaList:some View {
        if options.videoRedactions.isEmpty {
            LText("Drag on the video to hide an area.").font(.system(size:11)).foregroundStyle(.secondary)
        } else {
            PanelSection(title:"Hidden areas",trailing:"\(options.videoRedactions.count)") {
                ScrollView {
                    VStack(spacing:6) {
                        ForEach(Array(options.videoRedactions.enumerated()),id:\.offset) { i,area in
                            let selected=canvasSelection == .redaction(i)
                            HStack(spacing:8) {
                                Text(verbatim:"\(i+1)").font(.system(size:11,weight:.bold).monospacedDigit()).frame(width:18)
                                Text(verbatim:"\(timeLabel(area.start)) – \(timeLabel(area.end ?? duration))").font(.system(size:11).monospacedDigit())
                                Spacer(minLength:4)
                                Button { options.videoRedactions[i].start=min(playhead,(area.end ?? duration)-0.05) } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start at the playhead"))
                                Button { options.videoRedactions[i].end=max(playhead,area.start+0.05) } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End at the playhead"))
                                Button { removeArea(i) } label:{ Image(systemName:"trash") }.help(L10n.text("Remove this area"))
                            }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                                .padding(.horizontal,8).padding(.vertical,4)
                                .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                                .background(selected ? Color.nar.opacity(0.14):NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                                .contentShape(Rectangle())
                                .onTapGesture { canvasSelection = .redaction(i);seek(area.start) }
                        }
                    }
                }.frame(maxHeight:220)
                Button { clearAreas() } label:{ LText("Clear all") }
            }
        }
    }

    // MARK: Panels

    var trimVideoControls:some View {
        let end=options.end ?? duration
        return VStack(alignment:.leading,spacing:24) {
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:timeLabel(max(0,end-options.start))).font(.system(size:26,weight:.bold,design:.rounded)).monospacedDigit().tracking(-0.5)
                LText("of \(timeLabel(duration))").font(.system(size:12)).foregroundStyle(.secondary)
            }
            PanelSection(title:"Keep") {
                HStack { LText("Start");TextField("mm:ss.000",value:Binding(get:{options.start},set:{setTrimRange(TimeRange(start:min(max(0,$0),duration),end:options.end ?? duration))}),format:MediaTimecodeFormat());LText("End");TextField("mm:ss.000",value:Binding(get:{options.end ?? duration},set:{setTrimRange(TimeRange(start:options.start,end:min(max(0,$0),duration)))}),format:MediaTimecodeFormat()) }.textFieldStyle(.roundedBorder)
            }
            PanelSection(title:"Fade") {
                fadeRow("Fade in",value:$options.fadeIn)
                fadeRow("Fade out",value:$options.fadeOut)
            }
        }
    }
    func fadeRow(_ title:String,value:Binding<Double?>)->some View {
        HStack {
            LText(title).font(.system(size:12))
            Spacer()
            ChipRow(options:[(0.0,"Off"),(0.5,"0.5 s"),(1.0,"1 s"),(2.0,"2 s")],selection:Binding(get:{ value.wrappedValue ?? 0 },set:{ value.wrappedValue=$0 == 0 ? nil:$0 }),minimumWidth:44).frame(width:220)
        }
    }
    var cropVideoControls:some View {
        VStack(alignment:.leading,spacing:24) {
            cropControls
            PanelSection(title:"Turn") {
                HStack(spacing:8) {
                    PaletteButton(label:"Turn left",symbol:"rotate.left",selected:false) { turnVideo(by:-90) }
                    PaletteButton(label:"Turn right",symbol:"rotate.right",selected:false) { turnVideo(by:90) }
                    PaletteButton(label:"Flip",symbol:"arrow.left.and.right.righttriangle.left.righttriangle.right",selected:options.flipHorizontal) { options.flipHorizontal.toggle() }
                }
            }
        }
    }
    func turnVideo(by degrees:Int) { options.rotation=((options.rotation+degrees)%360+360)%360 }
    var speedControls:some View {
        VStack(alignment:.leading,spacing:24) {
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:"\(options.speed.formatted(.number.precision(.fractionLength(0...2))))×").font(.system(size:26,weight:.bold,design:.rounded)).monospacedDigit()
                LText("New length \(timeLabel(duration/max(0.05,options.speed)))").font(.system(size:12)).foregroundStyle(.secondary)
            }
            PanelSection(title:"Speed") {
                slider("Playback speed",value:Binding(get:{ options.speed },set:{ setSpeed(($0*20).rounded()/20) }),range:0.25...4,unit:"×")
            }
        }
    }
    func setSpeed(_ speed:Double) {
        options.speed=speed
        guard let player else { return }
        player.currentItem?.audioTimePitchAlgorithm = .spectral
        if isPlaying { player.rate=Float(speed) }
    }
    /// Edit Video: saves the frame at the playhead next to the video. It can wait for another job.
    func saveFrame() {
        guard let input else { return }
        var frame=OperationOptions();frame.snapshotTimes=[min(max(0,playhead),duration)]
        state.execute(.tool(.videoSnapshots),options:frame,inputs:[input])
    }
    func addSnapshot() {
        guard !options.snapshotTimes.contains(where:{ abs($0-playhead)<0.01 }) else { return }
        options.snapshotTimes.append(playhead);options.snapshotTimes.sort()
    }
    var snapshotControls:some View {
        VStack(alignment:.leading,spacing:24) {
            if !options.snapshotTimes.isEmpty {
                PanelSection(title:"Frames",trailing:"\(options.snapshotTimes.count)") {
                    if let source=playbackURL ?? input {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:96),spacing:8)],spacing:8) {
                            ForEach(Array(options.snapshotTimes.enumerated()),id:\.offset) { index,time in
                                VStack(spacing:4) {
                                    VideoFrameThumbnail(source:source,time:time).frame(height:62).clipShape(RoundedRectangle(cornerRadius:7)).onTapGesture { seek(time) }
                                    HStack(spacing:2) {
                                        Text(verbatim:timeLabel(time)).font(.system(size:10).monospacedDigit()).foregroundStyle(.secondary)
                                        Spacer(minLength:0)
                                        Button { options.snapshotTimes.remove(at:index) } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help(L10n.text("Remove this frame"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            PanelSection(title:"Save as") {
                ChipRow(options:[("png","PNG"),("jpg","JPG")],selection:Binding(get:{ options.snapshotFormat ?? "png" },set:{ options.snapshotFormat=$0 }),minimumWidth:80)
            }
        }
    }
    var splitControls:some View {
        VStack(alignment:.leading,spacing:24) {
            PanelSection(title:"Split points",trailing:options.splitPoints.isEmpty ? nil:"\(options.splitPoints.count)") {
                ForEach(Array(options.splitPoints.enumerated()),id:\.offset) { index,time in
                    HStack {
                        Image(systemName:"scissors").font(.system(size:11)).foregroundStyle(.secondary)
                        Button { seek(time) } label:{ Text(verbatim:timeLabel(time)).font(.system(size:12).monospacedDigit()) }.buttonStyle(.plain)
                        Spacer()
                        Button { options.equalClips=nil;options.splitPoints.remove(at:index) } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help(L10n.text("Remove this split"))
                    }
                }
                HStack {
                    Stepper(value:$equalClips,in:2...100) { LText("\(equalClips) equal parts").font(.system(size:12)) }
                    Spacer()
                    Button { options.equalClips=equalClips;options.splitPoints=(1..<equalClips).map{duration*Double($0)/Double(equalClips)} } label:{ LText("Split") }
                }
            }
            if splitIntervals.count>1 {
                PanelSection(title:"Parts") {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:6) { ForEach(Array(splitIntervals.enumerated()),id:\.offset) { index,range in
                            let discarded=options.discardedClips.contains(index)
                            Button {
                                if discarded { options.discardedClips.removeAll { $0 == index } }
                                else if splitIntervals.count-options.discardedClips.count>1 { options.discardedClips.append(index) }
                                selectedSplitClip=index;if processedPlayback { playOriginal(play:false) };seek(range.start)
                            } label:{
                                VStack(spacing:3) {
                                    LText("Part \(index+1)").font(.system(size:11,weight:.semibold))
                                    Text(verbatim:timeLabel(range.end-range.start)).font(.system(size:10).monospacedDigit())
                                    Image(systemName:discarded ? "eye.slash":"checkmark").font(.system(size:10))
                                }.frame(width:76,height:56).foregroundStyle(discarded ? Color.secondary:NarPalette.goldInk)
                                    .background(discarded ? NarPalette.surface:Color.nar.opacity(0.14),in:RoundedRectangle(cornerRadius:9,style:.continuous))
                            }.buttonStyle(.plain).help(L10n.text(discarded ? "Keep this part":"Leave out this part"))
                        } }
                    }
                    Toggle(isOn:$options.joinSplitClips) { LText("Save the kept parts as one video") }.toggleStyle(.checkbox)
                    Button { processedPreview() } label:{ Label { LText(previewBusy ? "Preparing…":"Play result") } icon:{ Image(systemName:"play.square") } }.disabled(previewBusy || !canApply)
                }
            }
        }
    }
}
