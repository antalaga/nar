import SwiftUI
import AppKit
import AVKit
import PDFKit
import NarCore

struct ToolEditor:View {
    @ObservedObject var state:AppState
    let tool:ToolKind
    private let originalInputs:[URL]
    let initialSection:PhotoSection?
    let initialVideoSection:VideoSection?
    let initialAudioSection:AudioSection?
    @State var audioSection:AudioSection?
    @State var videoSection:VideoSection?
    @State var selectedText:Int?
    @State var textDragStart:CGPoint?
    @State var section:PhotoSection?
    @State var canvasSelection:CanvasSelection?
    @State var history:[OperationOptions]=[]
    @State var stableOptions:OperationOptions?
    @State var inputs:[URL]
    @MainActor init(state:AppState,tool:ToolKind) {
        let opened=Self.editorTool(for:tool,inputs:state.inputs)
        self.state=state;self.tool=opened.tool;originalInputs=state.inputs;_inputs=State(initialValue:state.inputs)
        initialSection=opened.section;_section=State(initialValue:opened.section)
        initialVideoSection=opened.videoSection;_videoSection=State(initialValue:opened.videoSection)
        initialAudioSection=opened.audioSection;_audioSection=State(initialValue:opened.audioSection)
        if tool == .compress {
            let image=state.inputs.first.map{FileCategory.detect($0) == .image} ?? false
            let strength=image ? FormatPreferences.shared.imageCompressionStrength:FormatPreferences.shared.videoCompressionStrength
            _level=State(initialValue:CompressionLevel(stored:strength))
            _compressionSize=State(initialValue:image ? FormatPreferences.shared.imageCompressionSize:"original")
        }
    }
    @State var options=OperationOptions()
    @State var image:NSImage?
    @State var baseImage:CGImage?
    @State var showOriginal=false
    @State var previewSize:CGSize?
    /// The rendered preview, which the magnifier mark reads from.
    @State var previewImage:CGImage?
    /// Collage pictures in selection order, downsampled for the live preview.
    @State var collageThumbnails:[CGImage]=[]
    @State var collageThumbnailInputs:[URL]=[]
    /// The collage picture being arranged, as an index into the selection.
    @State var collageSelection:Int?
    @State var channelPreviewURL:URL?
    @State var waveform:[Float]=[]
    @State var processedWaveform:[Float]?
    @State var processedPlayback=false
    @State var leftWaveform:[Float]=[]
    @State var rightWaveform:[Float]=[]
    @State var mediaPreviewFolder:URL?
    @State var playbackURL:URL?
    @State var processedPreviewBusy=false
    @State var visualizationBusy=false
    @State var isLoading=true
    @State var readyToApply=false
    @State var loadRevision=UUID()
    @State var editorGeneration=UUID()
    @State var ownerWindowID:ObjectIdentifier?
    @State var previewToken=CancellationToken()
    @State var visualizationToken=CancellationToken()
    @State var visualizationReady=false
    @State var playingRange=false
    @State var playerReachedEnd=false
    @State var isPlaying=false
    @State var seekRevision=UUID()
    @State var seeking=false
    @State var previewError:String?
    @State var imageSize=CGSize(width:100,height:100)
    @State var pixelAspect=1.0
    @State var duration=0.0
    @State var frameRate=30.0
    @State var playhead=0.0
    @State var player:AVPlayer?
    @State var aspect="Free"
    @State var cropInteracting=false
    @State var width=0
    @State var height=0
    @State var targetEnabled=false
    @State var targetMode="MB"
    @State var targetValue=1.0
    @State var level=CompressionLevel.smaller
    @State var lossless=false
    @State var compressionEstimate:Int64?
    @State var estimateNote:String?
    @State var estimating=false
    /// False when the estimate comes from a sample: a short audio or video clip, or some of many files.
    @State var estimateIsExact=false
    @State var compressionSize="original"
    @State var annotationKind:ImageAnnotationKind = .arrow
    @State var annotationText="Text"
    @State var annotationColor=Color(cgColor:ImageEngine.color("#FF3B30"))
    @State var annotationStroke=3.0
    @State var annotationFont=24.0
    /// The photo text mark being typed on the picture.
    @State var editingMarkText:Int?=nil
    /// The video text being typed on the video.
    @State var editingVideoText:Int?=nil
    @State var annotationFontFamily="system"
    @State var previewZoom:CGFloat=1
    /// Changes to zoom the preview in on the crop, or back out.
    @State var cropZoomRequest=0
    @State var metadata:[String:String]=[:]
    @State var originalMetadata:[String:String]=[:]
    @State var metadataSearch=""
    @State var metadataRemoveAll=false
    @State var addingMetadataField=false
    @State var newMetadataKey="{XMP-dc}.Title"
    @State var newMetadataValue=""
    @State var selectedSplitClip:Int?
    @State var processedDuration:Double?
    @State var equalClips=2
    @State var moreLight=false
    @State var moreColor=false
    @State var moreDetail=false
    @State var showResize=false
    @State var keepRatio=true
    @State var showAllFields=false
    @State var showExactCrop=false
    @State var detectionNote:String?
    @State var detecting:ImageEngine.RedactionTarget?
    @State var detectProgress:Double?
    @State var rendering=false
    /// Set by a save from this window, so the window can close once the job is done.
    @State var submitted=false
    @State var pdfEditor=PDFPageEditorState()
    @StateObject var pdfUnlock=PDFUnlockModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) var locale

    var input:URL? { inputs.first }
    var previewBusy:Bool { processedPreviewBusy || visualizationBusy }
    var category:FileCategory { input.map(FileCategory.detect) ?? .other }
    var isGIFMetadata:Bool { input?.pathExtension.lowercased()=="gif" }
    var usesImageMetadata:Bool { category == .image || isGIFMetadata }
    var visual:Bool { [.editImage,.annotateImage,.cropImage,.frameImage,.redactImage,.createCollage].contains(tool) }
    var video:Bool { category == .video && ![.removeMetadata,.compress,.joinVideos].contains(tool) }
    var audio:Bool { category == .audio && tool != .removeMetadata && tool != .compress }
    /// Compress shows the compressed image next to its options, so the quality loss is visible before saving.
    /// With several files it would show only the first one, so the pane is left out.
    var compressImage:Bool { tool == .compress && category == .image && inputs.count == 1 }
    var sideBySide:Bool { visual || video || audio || compressImage }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                WindowCloseButton().frame(width:34,height:34)
                ZStack {
                    WindowDragRegion()
                    HStack(spacing:13) {
                        Image(systemName:FeatureCatalog.toolSymbols[tool] ?? "slider.horizontal.3").font(.system(size:19,weight:.medium)).foregroundStyle(Color.nar).frame(width:44,height:44).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:14))
                        VStack(alignment:.leading,spacing:5) { LText(FeatureCatalog.toolNames[tool] ?? tool.title).font(.system(size:21,weight:.bold,design:.rounded)).tracking(-0.5) }
                        Spacer()
                        NarPill(title:inputs.count>1 ? "\(inputs.count) files":input?.pathExtension.uppercased() ?? "FILE",symbol:"doc")
                    }.allowsHitTesting(false)
                }
            }.padding(.horizontal,20).padding(.vertical,17).frame(height:82).uiAuditProbe("editor.header")
            Divider()
            HStack(spacing:0) {
                if sideBySide {
                    Group {
                        if visual || compressImage {
                            VStack(alignment:.leading,spacing:10) {
                                Group { if tool == .createCollage { collageCanvas } else { imagePreview } }.disabled(isLoading || !readyToApply)
                                previewCaption
                            }.padding(20)
                        } else if video {
                            videoPane.disabled(isLoading || !readyToApply)
                        } else if audioEditor {
                            audioPane.disabled(isLoading || !readyToApply)
                        } else {
                            ScrollView { VStack(alignment:.leading,spacing:12) { mediaPreview.disabled(isLoading || !readyToApply);previewCaption }.padding(24) }
                        }
                    }.frame(minWidth:450,maxWidth:.infinity,maxHeight:.infinity).background(NarPalette.inset.opacity(0.55)).uiAuditProbe("editor.preview")
                    Divider()
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:22) {
                        if !sideBySide { Text(verbatim:inputs.count>1 ? L10n.uppercase("\(inputs.count) files"):input?.lastPathComponent ?? "").font(.system(size:10,weight:.bold,design:.rounded)).tracking(0.8).foregroundStyle(.secondary).lineLimit(2) }
                        if isLoading { ProgressView("Opening…").controlSize(.small).font(.caption) }
                        if tool == .organizePDF,pdfUnlock.needsPassword { PDFUnlockView(model:pdfUnlock,busy:isLoading || state.working) { loadRevision=UUID() } }
                        controls.disabled(isLoading || !readyToApply)
                        if let previewError { HStack(alignment:.top) { Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange);LText(previewError).font(.callout).fixedSize(horizontal:false,vertical:true);Spacer();Button { self.previewError=nil } label:{Image(systemName:"xmark")}.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss") } }
                    }.padding(24).frame(maxWidth:sideBySide ? .infinity:720,alignment:.leading)
                }.frame(width:sideBySide ? 360:nil).frame(maxWidth:sideBySide ? nil:.infinity,maxHeight:.infinity).uiAuditProbe("editor.options")
            }.uiAuditProbe("editor.body")
            if state.activeTool==tool,state.activeInputs==inputs,(state.working || state.error != nil) {
                JobProgressView(state:state).padding(.horizontal,20).padding(.vertical,10)
            }
            Divider()
            HStack(spacing:10) {
                Button { reset() } label:{Label("Reset",systemImage:"arrow.counterclockwise")}.buttonStyle(NarButtonStyle(.quiet)).uiAuditProbe("editor.reset").accessibilityIdentifier("editor.reset").disabled(isLoading)
                if photoEditor { Button { undoEdit() } label:{Label("Undo",systemImage:"arrow.uturn.backward")}.buttonStyle(NarButtonStyle(.quiet)).disabled(history.isEmpty || isLoading).help(L10n.text("Undo the last change (⌘Z)")) }
                Spacer()
                if canReplace {
                    Button { apply(copy:true) } label:{ LText("Save as Copy") }.buttonStyle(NarButtonStyle(.secondary)).accessibilityIdentifier("editor.copy").disabled(!canApply).help(L10n.text("Keep the original and save a new file (⇧⌘S)"))
                    Button { apply() } label:{ LText("Save").uiAuditProbe("editor.primary.label") }.buttonStyle(NarButtonStyle(.primary)).uiAuditProbe("editor.primary").accessibilityIdentifier("editor.primary").disabled(!canApply).help(L10n.text("Replace the original (⌘S)"))
                } else {
                    Button { apply() } label:{ LText(primaryTitle).uiAuditProbe("editor.primary.label") }.buttonStyle(NarButtonStyle(.primary)).uiAuditProbe("editor.primary").accessibilityIdentifier("editor.primary").disabled(!canApply).help(L10n.text("Save (⌘S)"))
                }
            }.padding(.horizontal,20).padding(.vertical,14).uiAuditProbe("editor.footer")
        }.frame(minWidth:sideBySide ? 900:480,minHeight:420).background(NarPalette.canvas).tint(.nar).buttonStyle(NarButtonStyle(.secondary,compact:true)).textFieldStyle(.roundedBorder)
            .uiAuditStatus(isLoading ? "loading":readyToApply ? "ready":"failed: "+(previewError ?? "Input did not become ready"))
            .narAnimation(value:state.working).task(id:loadRevision) { await load() }
            .task(id:renderKey) { await renderPreview() }
            .task(id:previewKey) { await recordHistory() }
            .onChange(of:"\(options.removeAudio ?? false)\(options.volume ?? 1)\(player.map { "\(ObjectIdentifier($0))" } ?? "")") { _ in if videoEditor { applySoundToPlayer() } }
            .onChange(of:"\(options.audioRedactions.map { "\($0.start)-\($0.end)" })\(options.volume ?? 1)\(player.map { "\(ObjectIdentifier($0))" } ?? "")\(processedPlayback)") { _ in applyAudioPreview() }
            .onAppear {
                guard EditorProbe.active else { return }
                EditorProbe.playhead={ playhead }
                EditorProbe.actions=["play":{ togglePlayback() },"split":{ addSplitPoint() },"frame":{ addSnapshot() }]
                EditorProbe.values=["splitPoints":{ "\(options.splitPoints)" },"frames":{ "\(options.snapshotTimes)" },"seeking":{ "\(seeking)" },"ready":{ "\(readyToApply) loading \(isLoading)" }]
            }
            .task(id:LivePreviewKey(settings:previewSettings,player:player.map(ObjectIdentifier.init),processed:processedPlayback,ready:readyToApply)) { await applyLivePreview() }
            .task(id:visualizationKey) { await renderVisualization() }
            .task(id:compressionKey) { await estimateCompression() }
            .onChange(of:previewKey) { _ in if processedPlayback { playOriginal(play:false) } }
            .background(WindowIdentityReader { ownerWindowID=$0 })
            .background(EditorKeyboardShortcuts(enabled:!isLoading && readyToApply && !state.working,closesOnEscape:true,onCommand:handleShortcut))
            .onReceive(NotificationCenter.default.publisher(for:NSWindow.willCloseNotification)) { notification in if let window=notification.object as? NSWindow,ownerWindowID==ObjectIdentifier(window) { disposeMedia() } }
            .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime).receive(on:DispatchQueue.main)) { notification in if let item=notification.object as? AVPlayerItem,item === player?.currentItem { playerReachedEnd=true } }
            .onChange(of:width) {
                if $0>0,tool == .editImage { options.width=$0 }
            }
            .onChange(of:height) {
                if $0>0,tool == .editImage { options.height=$0 }
            }
            .onChange(of:options.splitPoints) { _ in options.discardedClips=[];selectedSplitClip=nil }
            .onDeleteCommand { if canvasSelection != nil { deleteSelection() } else { discardSelectedClip() } }
            .onDisappear { disposeMedia();pdfUnlock.reset();options.password="" }
            .onChange(of:state.working) { working in
                // A finished save closes the editor. The toast says what happened and offers Undo.
                guard !working,submitted else { return }
                submitted=false
                if state.error == nil,let ownerWindowID,let window=NSApp.windows.first(where:{ObjectIdentifier($0)==ownerWindowID}) { window.close() }
            }
    }
    /// Tools whose result can take the original's place. Tools that make several files or combine files save new files only.
    var canReplace:Bool { ![.splitVideo,.videoSnapshots,.audioToVideo,.joinVideos,.mergePDF,.createCollage,.splitPDF,.createPDF].contains(tool) }
    var previewCaption:some View {
        HStack(spacing:6) {
            Text(input?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle)
            if visual || compressImage {
                let shown=showOriginal ? imageSize:photoEditor && (resized || section?.interactive == true) ? CGSize(width:width,height:height):(previewSize ?? imageSize)
                Text(verbatim:"·");Text(verbatim:"\(Int(shown.width)) × \(Int(shown.height))").monospacedDigit()
            }
            if rendering { ProgressView().controlSize(.mini) }
        }.font(.system(size:11)).foregroundStyle(.secondary)
    }
    var primaryTitle:String {
        switch tool {
        case .editImage:return "Save edited copy"
        case .annotateImage:return "Save annotated copy"
        case .frameImage:return "Save with background"
        case .redactImage,.redactVideo:return "Save redacted copy"
        case .redactAudio:return options.audioMode == "bleep" ? "Save bleeped copy":"Save muted copy"
        case .audioToVideo:return "Create visualization"
        case .removeMetadata:return "Save metadata copy"
        case .videoSnapshots:return "Save \(options.snapshotTimes.count) frame\(options.snapshotTimes.count==1 ? "":"s")"
        case .cropImage,.cropVideo:return "Save cropped copy"
        case .trimAudio,.trimVideo:return "Save trimmed copy"
        case .changeVideoSpeed:return "Save speed copy"
        case .audioChannels:return "Save audio copy"
        case .splitVideo:return options.joinSplitClips ? "Export one video":"Export clips"
        case .organizePDF:return "Save organized PDF"
        case .compress:return "Compress & save"
        default:return FeatureCatalog.toolNames[tool] ?? tool.title
        }
    }
    var canApply:Bool {
        guard !state.working,!isLoading,readyToApply,input != nil else { return false }
        switch tool {
        case .cropVideo where turnsVideo && !cropInteracting && (options.crop == nil || fullCrop):return true
        case .cropImage,.cropVideo:
            guard !cropInteracting,let crop=options.crop else { return false }
            if tool == .cropVideo,fullCrop { return false }
            let minSide=tool == .cropVideo ? MediaEngine.minimumVideoCropSide:1
            if tool == .cropImage,crop.x == 0,crop.y == 0,crop.width == imageSize.width,crop.height == imageSize.height { return false }
            return crop.x>=0 && crop.y>=0 && crop.width>=minSide && crop.height>=minSide && crop.x+crop.width<=imageSize.width && crop.y+crop.height<=imageSize.height
        case .removeMetadata where inputs.count>1:return metadataRemoveAll
        case .removeMetadata where isGIFMetadata && inputs.count == 1:return metadataRemoveAll
        case .splitVideo:return (!options.splitPoints.isEmpty || options.equalClips != nil) && options.discardedClips.count<splitIntervals.count
        case .videoSnapshots:return !options.snapshotTimes.isEmpty
        case .trimVideo:return options.start>0.001 || (options.end ?? duration)<duration-0.001 || (options.fadeIn ?? 0)>0 || (options.fadeOut ?? 0)>0
        case .annotateImage:return !options.imageAnnotations.isEmpty
        case .editVideo:return videoEdited && !cropInteracting
        case .editAudio:return audioEdited
        case .editImage:return (imageEdited || !fullCrop || !options.imageAnnotations.isEmpty || !options.redactions.isEmpty || options.imageFrame != nil) && !(options.imageFrame?.removeBackground == true && (previewError != nil || rendering))
        case .removeMetadata where inputs.count == 1 && usesImageMetadata:return metadataRemoveAll || removedCount>0 || metadata.contains { originalMetadata[$0.key] != $0.value }
        case .frameImage where options.imageFrame?.removeBackground == true:return previewError == nil && !rendering
        case .redactImage,.redactVideo:return !options.redactions.isEmpty
        case .redactAudio:return !options.audioRedactions.isEmpty
        default:return true
        }
    }
    @ViewBuilder var controls:some View {
        switch tool {
        case .compress: compressionControls
        case .cropImage: cropControls
        case .cropVideo: cropVideoControls
        case .editImage: photoControls
        case .editVideo: videoEditControls
        case .editAudio: audioEditControls
        case .annotateImage: annotationControls
        case .frameImage: frameControls
        case .createCollage: collageControls
        case .redactImage: redactionControls
        case .redactVideo: VStack(alignment:.leading,spacing:24) { redactionControls;videoAreaList }
        case .trimVideo: trimVideoControls
        case .trimAudio: trimControls
        case .changeVideoSpeed: speedControls
        case .normalizeAudio:
            slider("Target loudness",value:$options.targetLoudness,range:-40 ... -5,unit:"LUFS")
            slider("Loudness range",value:$options.loudnessRange,range:1...20,unit:"LU")
            slider("True peak limit",value:$options.truePeak,range:-9 ... -0.1,unit:"dBTP")
        case .audioChannels:
            Picker("Output",selection:$options.channels) { Text("Mono").tag(1);Text("Stereo").tag(2) }.pickerStyle(.segmented)
            slider("Left volume",value:$options.leftVolume,range:0...2,unit:"×");slider("Right volume",value:$options.rightVolume,range:0...2,unit:"×")
            HStack { Button("Preview Left") { previewChannel(0) };Button("Preview Right") { previewChannel(1) };Button("Original") { playOriginal() } }
        case .splitVideo: splitControls
        case .videoSnapshots: snapshotControls
        case .audioToVideo:
            Picker("Style",selection:$options.visualizationStyle) { Text("Waveform").tag("waveform");Text("Spectrum").tag("spectrum");Text("Bars").tag("bars");Text("Still image").tag("image") }
            if options.visualizationStyle == "image" { Button("Choose still image…") { let p=NSOpenPanel();if p.runModal() == .OK { options.visualizationImage=p.url } } }
            HStack { Text("Video size");Spacer();Button("Landscape") { width=1920;height=1080 };Button("Portrait") { width=1080;height=1920 };Button("Square") { width=1080;height=1080 } };dimensionFields
            if options.visualizationStyle == "image" { ColorPicker("Background",selection:colorBinding($options.backgroundColor)) }
        case .redactAudio:
            Picker("Style",selection:$options.audioMode) { Text("Bleep").tag("bleep");Text("Mute").tag("mute") }.pickerStyle(.segmented)
            timeRangeFields
            Button("Add Redaction") { options.audioRedactions.append(TimeRange(start:options.start,end:options.end ?? duration)) }
            ForEach(Array(options.audioRedactions.enumerated()),id:\.offset) { index,range in HStack { Text("\(timeLabel(range.start)) → \(timeLabel(range.end))");Spacer();Button { options.audioRedactions.remove(at:index) } label:{Image(systemName:"xmark.circle")} } }
        case .joinVideos,.mergePDF: orderControls
        case .organizePDF: pdfControls
        case .removeMetadata: metadataControls
        case .splitPDF:
            Stepper("Pages per file: \(options.pagesPerFile)",value:$options.pagesPerFile,in:1...1000)
            TextField("Page ranges, for example 1-3, 5",text:$options.pageRanges)
        default: EmptyView()
        }
    }
    /// Symlinked inputs count as the files they point to, as Finder counts them.
    var totalInputBytes:Int64 { inputs.reduce(0) { $0+Int64((try? $1.resolvingSymlinksInPath().resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) } }
    var inputExtension:String { input?.pathExtension.lowercased() ?? "" }
    var compressionEstimateText:String? {
        guard let compressionEstimate,!inputs.isEmpty else { return nil }
        let before=totalInputBytes,several=inputs.count>1
        if before>0,compressionEstimate>=before { return several ? "These files are already small. Nar keeps the originals.":"This file is already small. Nar keeps the original." }
        var text=(estimateIsExact ? "New size":"Estimated size")+(several ? " (all files): ":": ")+compressionEstimate.formatted(.byteCount(style:.file).locale(locale))
        if before>0 { text += " · "+(1-Double(compressionEstimate)/Double(before)).formatted(.percent.precision(.fractionLength(0)).locale(locale))+" smaller" }
        return text
    }
    var compressionKey:String { "\(lossless)|\(level.rawValue)|\(compressionSize)|\(width)x\(height)|\(targetEnabled)|\(targetMode)|\(targetValue)|\(readyToApply)|\(isLoading)|"+inputs.map(\.path).joined(separator:"\0") }
    /// The Compress settings for the current controls, or a message that says what to fix.
    func compressionOptions()->(options:OperationOptions?,error:String?) {
        var applied=options
        if lossless { applied.losslessCompression=true;applied.width=nil;applied.height=nil;return (applied,nil) }
        // The size fields hold the first file's dimensions; only Custom sends them. Presets scale each file from its own size.
        if category == .image,compressionSize == "custom" { applied.width=width>0 ? width:nil;applied.height=height>0 ? height:nil } else { applied.width=nil;applied.height=nil }
        if category == .image {
            if let edge=["large":2560,"medium":1920,"small":1280][compressionSize] { applied.imageMaxEdge=edge } else if let percent=Double(compressionSize) { applied.imageScale=percent/100 }
        }
        applied.compressionLevel=level;applied.quality=level.imageQuality
        if targetEnabled {
            guard targetValue.isFinite,targetValue>0 else { return (nil,"Enter a positive, finite target size.") }
            if targetMode=="percent" {
                guard targetValue<100 else { return (nil,"Enter a reduction greater than 0% and less than 100%.") }
                applied.percentage=targetValue
            } else {
                let bytes=targetValue*(targetMode=="MB" ? 1_000_000:1_000)
                guard bytes.isFinite,bytes>=1,bytes<Double(Int64.max) else { return (nil,"Enter a target of at least one byte and less than \(Int64.max) bytes.") }
                applied.targetBytes=Int64(bytes)
            }
        }
        return (applied,nil)
    }
    func estimateCompression() async {
        let isImage=category == .image,media=category == .audio || category == .video
        // A mixed selection has no single estimate: each file type compresses differently.
        let sameKind=inputs.allSatisfy { FileCategory.detect($0) == category }
        guard tool == .compress,readyToApply,!isLoading,let input,sameKind,isImage || (media && (lossless || !targetEnabled)) else { compressionEstimate=nil;estimateNote=nil;estimating=false;return }
        let result=compressionOptions()
        guard let settings=result.options else { compressionEstimate=nil;estimateNote=result.error;estimating=false;return }
        let token=CancellationToken(),generation=editorGeneration,files=inputs,totalBefore=totalInputBytes
        estimating=true
        do {
            // Wait for the controls to settle; a newer setting cancels this task.
            try await Task.sleep(nanoseconds:isImage ? 250_000_000:500_000_000)
            if compressImage {
                let preview=try await withTaskCancellationHandler { try await Task.detached { try ImageEngine.compressionPreview(input,options:settings,token:token) }.value } onCancel:{ token.cancel() }
                guard generation==editorGeneration,!Task.isCancelled else { return }
                image=NSImage(cgImage:preview.image,size:.zero);previewSize=CGSize(width:preview.image.width,height:preview.image.height);compressionEstimate=preview.bytes;estimateIsExact=true
            } else {
                // Compress up to 20 images (5 audio or video samples) and scale the result to the whole selection.
                let sample=Array(files.prefix(isImage ? 20:5))
                let sizes=try await withTaskCancellationHandler { try await Task.detached { () throws -> (before:Int64,after:Int64) in
                    var before:Int64=0,after:Int64=0
                    for url in sample {
                        try token.check()
                        before += Int64((try? url.resolvingSymlinksInPath().resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
                        after += isImage ? try ImageEngine.compressedSize(url,options:settings,token:token):try MediaEngine.compressionEstimate(url,options:settings,token:token)
                    }
                    return (before,after)
                }.value } onCancel:{ token.cancel() }
                guard generation==editorGeneration,!Task.isCancelled else { return }
                let whole=sample.count == files.count
                compressionEstimate=whole || sizes.before == 0 ? sizes.after:Int64(Double(sizes.after)/Double(sizes.before)*Double(totalBefore))
                estimateIsExact=isImage && whole
            }
            estimateNote=nil;estimating=false
        } catch {
            guard generation==editorGeneration,!Task.isCancelled,!(error is CancellationError) else { return }
            compressionEstimate=nil;estimateNote=error.localizedDescription;estimating=false
        }
    }
    var isCropTool:Bool { tool == .cropImage || tool == .cropVideo }
    var cropAspectRatio:CGFloat? {
        if aspect == "Original" { return workSize.width/max(1,workSize.height) }
        let parts=aspect.split(separator:":").compactMap{Double($0)}
        return parts.count==2 ? parts[0]/parts[1]:nil
    }
    func cropDimension(width isWidth:Bool)->Binding<Int> {
        Binding(get:{isWidth ? width:height},set:{value in
            var rect=options.crop ?? EditRect(x:0,y:0,width:workSize.width,height:workSize.height)
            if isWidth { rect.width=Double(value);if let ratio=cropAspectRatio { rect.height=rect.width/ratio } }
            else { rect.height=Double(value);if let ratio=cropAspectRatio { rect.width=rect.height*ratio } }
            setCrop(rect)
        })
    }
    func cropInteraction(_ active:Bool) {
        cropInteracting=active
        if active,let window=NSApp.keyWindow,ownerWindowID==ObjectIdentifier(window) { window.makeFirstResponder(nil) }
    }
    var dimensionFields:some View { HStack { number("W",value:$width);number("H",value:$height);Text("px").foregroundStyle(.secondary) } }
    var collageControls:some View {
        let settings=options.collage ?? .init()
        return VStack(alignment:.leading,spacing:14) {
            Picker("Style",selection:collage(\.layout)) { ForEach(CollageLayout.allCases,id:\.self) { LText($0.title).tag($0) } }
            if settings.layout == .grid { Stepper("Columns: \(settings.columns)",value:collage(\.columns),in:1...12) }
            Picker("Canvas",selection:collage(\.aspectRatio)) {
                Text("Square · 1:1").tag(1.0);Text("Landscape · 16:9").tag(16.0/9);Text("Landscape · 3:2").tag(3.0/2);Text("Landscape · 4:3").tag(4.0/3)
                Text("Portrait · 9:16").tag(9.0/16);Text("Portrait · 4:5").tag(4.0/5);Text("Portrait · 2:3").tag(2.0/3)
            }
            number("Canvas width",value:collage(\.width))
            Picker("Image fit",selection:collage(\.imageFit)) { Text("Fill cells (crop edges)").tag(ImageFit.fill);Text("Fit whole image").tag(ImageFit.fit) }
            number("Spacing",value:collage(\.spacing));number("Outer padding",value:collage(\.outerPadding));slider("Corners",value:collage(\.cornerRadius),range:0...100,reset:CollageOptions().cornerRadius)
            ColorPicker("Background",selection:colorBinding(collage(\.backgroundColor),preservingOpacity:true))
            HStack { Button("Background Image…") { let panel=NSOpenPanel();if panel.runModal() == .OK { var c=options.collage ?? .init();c.backgroundImage=panel.url;options.collage=c } };if settings.backgroundImage != nil { Button("Remove Image") { var c=options.collage ?? .init();c.backgroundImage=nil;options.collage=c } } }
            Divider()
            collageArrangeControls
        }
    }
    /// Moves the picture in cell `slot` by `step` cells.
    func moveCollageCell(_ slot:Int,by step:Int) {
        var c=options.collage ?? .init();var order=c.cellImages(count:inputs.count)
        guard order.indices.contains(slot),order.indices.contains(slot+step) else { return }
        order.swapAt(slot,slot+step);c.imageOrder=order;options.collage=c
    }
    func collageAdjustment(_ source:Int)->Binding<CollageImageAdjustment> {
        Binding(get:{ (options.collage ?? .init()).adjustment(forImage:source) },set:{ var c=options.collage ?? .init();c.setAdjustment($0,forImage:source);options.collage=c })
    }
    var collageArrangeControls:some View {
        let settings=options.collage ?? .init(),order=settings.cellImages(count:inputs.count)
        return VStack(alignment:.leading,spacing:12) {
            LText("Arrange").font(.headline)
            LText("Drag a picture to move it in its cell. Drag its grip, or hold Option and drag, to swap two pictures. Pinch to zoom. Double-click to center.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let source=collageSelection,inputs.indices.contains(source) {
                let adjustment=collageAdjustment(source)
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(inputs[source].lastPathComponent).font(.system(size:12,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { collageSelection=nil } label:{ Image(systemName:"xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("Deselect"))
                    }
                    slider("Zoom",value:Binding(get:{ adjustment.wrappedValue.zoom },set:{ adjustment.wrappedValue.zoom=$0 }),range:CollageImageAdjustment.zoomRange,unit:"×",reset:1)
                    HStack {
                        Button("Center") { adjustment.wrappedValue.focus = .init(x:0.5,y:0.5) }
                        Button("Reset") { adjustment.wrappedValue = .init() }.disabled(adjustment.wrappedValue.isDefault)
                        Spacer()
                        let slot=order.firstIndex(of:source) ?? 0
                        Button { moveCollageCell(slot,by:-1) } label:{ Image(systemName:"arrow.left") }.disabled(slot == 0).help(L10n.text("Swap with the previous cell"))
                        Button { moveCollageCell(slot,by:1) } label:{ Image(systemName:"arrow.right") }.disabled(slot >= order.count-1).help(L10n.text("Swap with the next cell"))
                    }
                }.padding(10).background(Color.nar.opacity(0.08),in:RoundedRectangle(cornerRadius:10,style:.continuous))
            }
            ForEach(Array(order.enumerated()),id:\.offset) { slot,source in
                HStack(spacing:8) {
                    Text("\(slot+1)").foregroundStyle(.secondary).monospacedDigit().frame(width:18)
                    if collageThumbnails.indices.contains(source) { Image(decorative:collageThumbnails[source],scale:1).resizable().scaledToFill().frame(width:30,height:30).clipShape(RoundedRectangle(cornerRadius:5)) }
                    Text(inputs.indices.contains(source) ? inputs[source].lastPathComponent:"").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { moveCollageCell(slot,by:-1) } label:{ Image(systemName:"chevron.up") }.disabled(slot == 0)
                    Button { moveCollageCell(slot,by:1) } label:{ Image(systemName:"chevron.down") }.disabled(slot == order.count-1)
                }
                .font(.system(size:12)).padding(4)
                .background(collageSelection == source ? Color.nar.opacity(0.14):Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle()).onTapGesture { collageSelection=source }
            }
            HStack {
                Button { var c=options.collage ?? .init();c.imageOrder=Array(inputs.indices).shuffled();options.collage=c } label:{ Label("Shuffle",systemImage:"shuffle") }
                Button { var c=options.collage ?? .init();c.imageAdjustments=[];c.imageOrder=[];options.collage=c } label:{ Label("Reset arrangement",systemImage:"arrow.counterclockwise") }
                    .disabled(settings.imageAdjustments.isEmpty && settings.imageOrder.isEmpty)
            }
        }
    }
    var collageCanvas:some View {
        CollageCanvas(preview:previewImage == nil ? nil:image,thumbnails:collageThumbnails,settings:Binding(get:{ options.collage ?? .init() },set:{ options.collage=$0 }),selection:$collageSelection)
            .frame(minHeight:200,maxHeight:.infinity).background(Color.black.opacity(0.94)).clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
    }
    var trimControls:some View {
        VStack(spacing:14) { timeRangeFields;if tool == .trimAudio { Toggle("Remove silence from beginning and end",isOn:$options.trimSilence);if options.trimSilence { slider("Silence threshold",value:$options.silenceThresholdDb,range:-80 ... -10,unit:"dB") } };LText("Selected duration: \(timeLabel(max(0,(options.end ?? duration)-options.start)))").font(.caption).foregroundStyle(.secondary) }
    }
    var timeRangeFields:some View {
        VStack(spacing:8) {
            HStack { Text("Start");TextField("mm:ss.000",value:Binding(get:{options.start},set:{setTrimRange(TimeRange(start:min(max(0,$0),duration),end:options.end ?? duration))}),format:MediaTimecodeFormat());Text("End");TextField("mm:ss.000",value:Binding(get:{options.end ?? duration},set:{setTrimRange(TimeRange(start:options.start,end:min(max(0,$0),duration)))}),format:MediaTimecodeFormat()) }.textFieldStyle(.roundedBorder)
            // Mark at the playhead without remembering the I/O shortcuts.
            HStack { Button("Set Start Here",action:markStart).help("Set start at playhead (I)");Button("Set End Here",action:markEnd).help("Set end at playhead (O)") }.disabled(player == nil || processedPlayback)
        }
    }
    var splitIntervals:[TimeRange] {
        let points=[0]+options.splitPoints.filter{$0>0 && $0<duration}.sorted()+[duration]
        return zip(points,points.dropFirst()).map{TimeRange(start:$0.0,end:$0.1)}
    }
    var splitEditingControls:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Select a clip and press Delete to remove it from the result.").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:5) { ForEach(Array(splitIntervals.enumerated()),id:\.offset) { index,range in
                    Button { selectedSplitClip=index;if processedPlayback { playOriginal(play:false) };seek(range.start) } label:{
                        VStack(spacing:4) { LText("Clip \(index+1)").font(.caption.bold());Text(timeLabel(range.end-range.start)).font(.caption2.monospacedDigit()) }.frame(width:max(65,300*(range.end-range.start)/max(0.001,duration)),height:46).strikethrough(options.discardedClips.contains(index)).foregroundStyle(options.discardedClips.contains(index) ? Color.secondary:Color.primary).background(selectedSplitClip==index ? Color.nar.opacity(0.3):Color.primary.opacity(0.08)).cornerRadius(6)
                    }.buttonStyle(.plain).opacity(options.discardedClips.contains(index) ? 0.4:1)
                } }.focusable()
            }
            HStack { Button("Delete Clip") { discardSelectedClip() }.disabled(selectedSplitClip==nil || splitIntervals.count-options.discardedClips.count<=1);Button("Restore Clips") { options.discardedClips=[] }.disabled(options.discardedClips.isEmpty);Spacer() }
            HStack { Button(previewBusy ? "Preparing…":"Play Result") { processedPreview() }.disabled(previewBusy || !canApply);Button("Export One Video") { apply(joinedSplit:true) }.disabled(!canApply) }
        }
    }
    func discardSelectedClip() {
        guard tool == .splitVideo,let selectedSplitClip,splitIntervals.indices.contains(selectedSplitClip),!options.discardedClips.contains(selectedSplitClip),splitIntervals.count-options.discardedClips.count>1 else { return }
        options.discardedClips.append(selectedSplitClip)
    }
    func setCompressionDimensions(_ value:String) {
        guard value != "custom" else { return }
        let maximum=["large":2560.0,"medium":1920.0,"small":1280.0][value]
        let factor:Double
        if let maximum { factor=min(1,maximum/Double(max(imageSize.width,imageSize.height))) }
        else { factor=value=="original" ? 1:(Double(value) ?? 100)/100 }
        width=max(1,Int(imageSize.width*factor));height=max(1,Int(imageSize.height*factor))
    }
    var orderControls:some View {
        VStack(alignment:.leading,spacing:12) { Text("Playback / document order").font(.headline);ForEach(Array(inputs.enumerated()),id:\.offset) { index,url in HStack {
            Text("\(index+1)").foregroundStyle(.secondary).frame(width:20);Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:28,height:28);Text(url.lastPathComponent).lineLimit(1);Spacer()
            Button { inputs.swapAt(index,index-1) } label:{Image(systemName:"chevron.up")}.disabled(index==0)
            Button { inputs.swapAt(index,index+1) } label:{Image(systemName:"chevron.down")}.disabled(index==inputs.count-1)
        } } }.disabled(state.working)
    }
    var pdfControls:some View {
        VStack(alignment:.leading,spacing:14) {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:110))],spacing:14) { ForEach(Array(pdfEditor.pages.enumerated()),id:\.offset) { index,page in VStack { Image(nsImage:page.thumbnail(of:NSSize(width:100,height:140),for:.cropBox)).resizable().scaledToFit().frame(height:140);Text("\(index+1)").font(.caption) }.padding(8).background(pdfEditor.selectedPage==index ? Color.nar.opacity(0.2):Color.primary.opacity(0.03)).cornerRadius(8).onTapGesture{pdfEditor.select(index)} } }
            HStack {
                Button("Rotate") { pdfEditor.rotateSelected() }.disabled(!pdfEditor.hasSelection)
                Button("Duplicate") { pdfEditor.duplicateSelected() }.disabled(!pdfEditor.hasSelection)
                Button("Delete") { pdfEditor.deleteSelected() }.disabled(!pdfEditor.canDelete)
                Button("Move Left") { pdfEditor.moveSelected(by:-1) }.disabled(!pdfEditor.canMoveLeft)
                Button("Move Right") { pdfEditor.moveSelected(by:1) }.disabled(!pdfEditor.canMoveRight)
            }
            Toggle("Make all pages the same width",isOn:$options.pdfUniformWidth)
        }
    }
    var metadataControls:some View {
        VStack(alignment:.leading,spacing:12) {
            metadataSummary
            if inputs.count>1 { batchMetadataControls } else { singleMetadataControls }
        }
    }
    static let sizeFormatter:ByteCountFormatter = { let f=ByteCountFormatter();f.countStyle = .file;return f }()
    func fileBytes(_ url:URL)->Int64 { Int64((try? url.resolvingSymlinksInPath().resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) }
    func sizeText(_ bytes:Int64)->String { Self.sizeFormatter.string(fromByteCount:bytes) }
    var metadataSummary:some View {
        let facts:[(String,String)]={
            var rows:[(String,String)]=[(inputs.count>1 ? "Total size":"Size",sizeText(totalInputBytes))]
            if inputs.count>1 { rows.append(("Files","\(inputs.count)")) }
            else {
                if let w=metadata["PixelWidth"] ?? metadata["{Exif}.PixelXDimension"],let h=metadata["PixelHeight"] ?? metadata["{Exif}.PixelYDimension"] { rows.append(("Dimensions","\(w) × \(h)")) }
                rows.append(("Type",inputExtension.uppercased()))
                if !metadata.isEmpty { rows.append(("Fields","\(metadata.count)")) }
            }
            return rows
        }()
        return HStack(alignment:.top,spacing:22) {
            ForEach(facts,id:\.0) { fact in
                VStack(alignment:.leading,spacing:3) {
                    Text(verbatim:L10n.uppercase(fact.0)).font(.system(size:9,weight:.bold,design:.rounded)).tracking(0.8).foregroundStyle(.secondary)
                    Text(verbatim:fact.1).font(.system(size:fact.0.hasSuffix("size") || fact.0 == "Size" ? 22:15,weight:.semibold,design:.rounded))
                }
            }
            Spacer(minLength:0)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(NarPalette.sand.opacity(0.6),in:RoundedRectangle(cornerRadius:14)).accessibilityElement(children:.combine)
    }
    var batchMetadataControls:some View {
        VStack(alignment:.leading,spacing:10) {
            Button { metadataRemoveAll.toggle() } label:{ Label { LText("Remove all metadata") } icon:{ Image(systemName:metadataRemoveAll ? "checkmark.circle.fill":"trash") } }
                .buttonStyle(NarButtonStyle(metadataRemoveAll ? .primary:.secondary)).accessibilityIdentifier("editor.metadata.removeAll")
            LText("FILES").font(.system(size:10,weight:.bold,design:.rounded)).tracking(0.8).foregroundStyle(.secondary)
            ForEach(inputs,id:\.self) { url in
                HStack { Image(systemName:"doc").foregroundStyle(.secondary);Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle);Spacer();Text(verbatim:sizeText(fileBytes(url))).font(.caption).foregroundStyle(.secondary) }.font(.system(size:12))
            }
        }
    }
    var removedCount:Int { originalMetadata.keys.filter{metadata[$0]==nil}.count }
    var visibleMetadata:[String] { metadata.keys.sorted().filter{metadataSearch.isEmpty || $0.localizedCaseInsensitiveContains(metadataSearch) || (metadata[$0] ?? "").localizedCaseInsensitiveContains(metadataSearch)} }
    var metadataGroups:[String] { Array(Set(visibleMetadata.map(metadataGroup))).sorted() }
    func metadataGroup(_ key:String)->String { if let separator=key.firstIndex(of:category == .image ? ".":":") { return String(key[..<separator]) };return category == .pdf ? "Document":"File" }
    var imagePreview:some View {
        let part=activeSection
        let editing=photoEditor && part?.interactive == true && !showOriginal
        let crop:EditRect?=photoEditor ? (part == .crop ? options.crop:nil):(tool == .cropImage ? options.crop:nil)
        let cropping=photoEditor ? part == .crop:tool == .cropImage
        let redacting=photoEditor ? part == .redact:tool == .redactImage
        let marking=photoEditor ? part == .markup:tool == .annotateImage
        let size=showOriginal ? imageSize:editing ? workSize:(previewSize ?? imageSize)
        return ImageEditPreview(image:showOriginal ? baseImage.map{NSImage(cgImage:$0,size:.zero)}:image,imageSize:size,crop:showOriginal ? nil:crop,
            redactions:redacting && !showOriginal ? options.redactions:[],annotations:marking && !showOriginal ? options.imageAnnotations:[],
            redactionColor:Color(cgColor:ImageEngine.color(options.backgroundColor).copy(alpha:CGFloat(RedactionStrength.opacity(options.redactionStrength)))!),activeRedactions:redacting && options.redactionMode != "black" ? []:nil,
            zoom:$previewZoom,onStroke:marking ? addAnnotation:nil,onMoveAnnotation:{i,r,points in guard options.imageAnnotations.indices.contains(i) else { return };options.imageAnnotations[i].rect=r;options.imageAnnotations[i].points=points},
            onMoveRedaction:redacting ? {i,r in options.redactions[i]=r}:nil,onMoveCrop:cropping ? {r in setCrop(r)}:nil,cropEnabled:cropping && !showOriginal,cropAspectRatio:cropAspectRatio,onCropInteraction:cropInteraction,zoomsToCrop:cropping,cropZoomRequest:cropZoomRequest,
            annotationStyle:marking && !showOriginal ? annotationStyle:nil,annotationSource:previewImage ?? baseImage,liveAnnotations:photoEditor,selection:$canvasSelection,
            dimOutside:editing && part != .crop && !fullCrop ? options.crop:nil,panByDrag:!editing && !(tool == .cropImage || tool == .redactImage || tool == .annotateImage),onPlace:marking ? placeMark:nil,
            editingText:marking && !showOriginal ? editingMarkText:nil,onBeginText:marking ? { i in canvasSelection = .annotation(i);editingMarkText=i }:nil,
            onTextChange:{ i,text in setMarkText(i,text) },onEndText:{ endMarkText() }) { rect in
            if cropping { setCrop(rect) } else if redacting { options.redactions.append(rect);canvasSelection = .redaction(options.redactions.count-1) }
        }.frame(minHeight:200,maxHeight:.infinity).background(Color.black.opacity(0.94)).clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
        .overlay(alignment:.bottomTrailing) {
            HStack(spacing:0) {
                if comparesWithOriginal { HoldToCompare(showingOriginal:$showOriginal);Divider().frame(height:16) }
                if cropping,!showOriginal,options.crop != nil,!(photoEditor && fullCrop) {
                    let zoomed=previewZoom>1.001
                    Button { cropZoomRequest+=1 } label:{ Image(systemName:zoomed ? "arrow.down.right.and.arrow.up.left":"plus.magnifyingglass").frame(width:22,height:22).contentShape(Rectangle()) }
                        .buttonStyle(.plain).font(.system(size:11,weight:.semibold)).padding(.leading,6)
                        .help(L10n.text(zoomed ? "Show the whole photo":"Zoom in on the crop")).accessibilityLabel(L10n.text(zoomed ? "Show the whole photo":"Zoom in on the crop"))
                    Divider().frame(height:16)
                }
                ZoomControl(zoom:$previewZoom)
            }.padding(.vertical,2).background(.regularMaterial,in:Capsule()).environment(\.colorScheme,.dark).padding(12)
        }
    }
    /// Tools whose preview differs from the original as a whole picture.
    var comparesWithOriginal:Bool { [.compress,.editImage,.frameImage,.redactImage,.annotateImage].contains(tool) }
    // The player stretches non-square pixels, so the canvas over it works in displayed
    // units while crop and redaction areas stay in video pixels.
    func shown(_ r:EditRect)->EditRect { EditRect(x:r.x*pixelAspect,y:r.y,width:r.width*pixelAspect,height:r.height) }
    func stored(_ r:EditRect)->EditRect { EditRect(x:r.x/pixelAspect,y:r.y,width:r.width/pixelAspect,height:r.height) }
    var mediaPreview:some View {
        VStack(spacing:10) {
            if let player {
                ZStack {
                    PlayerView(player:player,onTime:updatePlayhead,onPlayback:{isPlaying=$0},hiddenControls:true)
                        .id(ObjectIdentifier(player)).frame(height:audio && tool != .audioToVideo ? 0:330)
                    if (tool == .cropVideo || tool == .redactVideo) && !processedPlayback { ImageEditPreview(image:nil,imageSize:CGSize(width:imageSize.width*pixelAspect,height:imageSize.height),crop:tool == .cropVideo ? options.crop.map(shown):nil,redactions:options.redactions.map(shown),annotations:[],redactionColor:Color(cgColor:ImageEngine.color(options.backgroundColor).copy(alpha:CGFloat(RedactionStrength.opacity(options.redactionStrength)))!),activeRedactions:tool == .redactVideo ? activeVideoRegions:nil,onMoveRedaction:{i,r in let r=stored(r);options.redactions[i]=r;if options.videoRedactions.indices.contains(i) { options.videoRedactions[i].rect=r }},onMoveCrop:{ setCrop(stored($0)) },cropEnabled:tool == .cropVideo,cropAspectRatio:cropAspectRatio,onCropInteraction:cropInteraction) { rect in let rect=stored(rect);if tool == .cropVideo { setCrop(rect) } else { options.redactions.append(rect);options.videoRedactions.append(VideoRedaction(rect:rect,start:options.start,end:options.end)) } }.frame(height:330) }
                }.cornerRadius(10)
            }
            if tool == .audioToVideo {
                if previewBusy { ProgressView("Preparing visualization…") }
                if visualizationReady { Text("Preview uses the first 12 seconds. Export includes the full recording.").font(.caption).foregroundStyle(.secondary) }
            }
            if !(tool == .splitVideo && processedPlayback) { mediaTimeline }
            if audio && tool != .audioToVideo {
                if waveform.isEmpty { ProgressView("Reading waveform…").frame(height:80) }
                else if tool == .audioChannels,!leftWaveform.isEmpty {
                    channelWaveform("L",peaks:leftWaveform,gain:options.leftVolume)
                    channelWaveform("R",peaks:rightWaveform,gain:options.rightVolume)
                }
                else { AudioWaveformView(peaks:processedWaveform ?? waveform,duration:duration,current:playhead,selection:tool == .trimAudio ? TimeRange(start:options.start,end:options.end ?? duration):nil,redactions:options.audioRedactions,rangeEnabled:tool == .trimAudio || tool == .redactAudio,onSeek:seek,onRange:{start,end in options.start=start;options.end=end;if tool == .redactAudio { options.audioRedactions.append(TimeRange(start:start,end:end)) }}).frame(height:90) }
            }
            if duration>0 { Slider(value:Binding(get:{min(playhead,playbackDuration)},set:seek),in:0...max(0.001,playbackDuration)).tint(.nar) }
            HStack { Button { seek(max(0,playhead-1/frameRate)) } label:{Image(systemName:"backward.end")}.accessibilityLabel("Previous frame").help("Previous frame");Button(action:togglePlayback) { Image(systemName:isPlaying ? "pause.fill":"play.fill") }.accessibilityLabel(isPlaying ? "Pause":"Play").help("Play / Pause (Space)");Button { seek(min(playbackDuration,playhead+1/frameRate)) } label:{Image(systemName:"forward.end")}.accessibilityLabel("Next frame").help("Next frame");Spacer();Text("\(timeLabel(playhead)) / \(timeLabel(playbackDuration))").font(.caption.monospacedDigit()) }
            if (audio && tool != .audioToVideo && tool != .trimAudio) || tool == .redactVideo { HStack { Button("Original") { playOriginal() };Button(previewBusy ? "Preparing…":"Preview Processed") { processedPreview() }.disabled(previewBusy || (tool == .redactVideo || tool == .redactAudio) && !canApply) } }
            if tool == .redactVideo,processedPlayback { Text("Processed preview. Choose Original to edit areas.").font(.caption).foregroundStyle(.secondary) }
            if tool == .trimAudio || tool == .trimVideo { Button("Play Selected Range",action:playSelectedRange).help("Play selected range (⇧Space)") }
            LText(mediaShortcutHint).font(.system(size:10)).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    var playbackDuration:Double { if processedPlayback,let processedDuration { return processedDuration };return tool == .audioToVideo && visualizationReady ? min(duration,12):duration }
    var activeVideoRegions:Set<Int> { options.redactionMode == "blur" ? []:Set(options.videoRedactions.enumerated().filter{playhead >= $0.element.start && playhead < ($0.element.end ?? duration)}.map{$0.offset}) }
    @ViewBuilder var mediaTimeline:some View {
        if duration>0 {
            if tool == .trimVideo || tool == .trimAudio {
                MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:options.start,end:options.end ?? duration)],label:"Trim",source:playbackURL ?? input,thumbnails:tool == .trimVideo,onSeek:seek,onChange:{_,range in setTrimRange(range)})
            } else if tool == .redactAudio {
                Text("Drag a range to move it; drag its edges to resize. Drag empty space to add.").font(.caption).foregroundStyle(.secondary)
                MediaTimeRangeLane(duration:duration,current:playhead,ranges:options.audioRedactions,label:options.audioMode == "mute" ? "Mute":"Bleep",onSeek:seek,onChange:{i,r in options.audioRedactions[i]=r},onAdd:{options.audioRedactions.append($0)})
            } else if tool == .redactVideo {
                ForEach(Array(options.videoRedactions.enumerated()),id:\.offset) { i,r in
                    HStack { LText("Area \(i+1)").font(.caption).frame(width:45);MediaTimeRangeLane(duration:duration,current:playhead,ranges:[TimeRange(start:r.start,end:r.end ?? duration)],label:"",onSeek:seek,onChange:{_,range in options.videoRedactions[i].start=range.start;options.videoRedactions[i].end=range.end}) }
                }
            } else if let source=playbackURL ?? input,tool == .splitVideo || tool == .videoSnapshots {
                VideoPointTimeline(source:source,duration:duration,current:playhead,points:tool == .splitVideo ? options.splitPoints:[],onSeek:seek,onChange:{i,time in options.equalClips=nil;let lower=i>0 ? options.splitPoints[i-1]+0.05:0.05;let upper=i+1<options.splitPoints.count ? options.splitPoints[i+1]-0.05:duration-0.05;options.splitPoints[i]=min(max(time,lower),max(lower,upper))})
            }
        }
    }
    func channelWaveform(_ title:String,peaks:[Float],gain:Double)->some View {
        HStack { LText(title).font(.caption.bold()).frame(width:15);AudioWaveformView(peaks:peaks.map{min(1,$0*Float(gain))},duration:duration,current:playhead,selection:nil,redactions:[],rangeEnabled:false,onSeek:seek,onRange:{_,_ in}).frame(height:50) }
    }
    func load() async {
        guard let input else { return }
        let generation=editorGeneration,token=previewToken
        isLoading=true;readyToApply=false
        defer { if generation==editorGeneration,!token.isCancelled { isLoading=false } }
        do {
            try checkGeneration(generation,token:token)
            if category == .image {
                let cg=try await Task.detached { try ImageEngine.load(input) }.value
                try checkGeneration(generation,token:token)
                baseImage=cg;image=NSImage(cgImage:cg,size:.zero);imageSize=CGSize(width:cg.width,height:cg.height);width=cg.width;height=cg.height
                if tool == .compress { setCompressionDimensions(compressionSize) }
                if tool == .cropImage { setCrop(EditRect(x:0,y:0,width:imageSize.width,height:imageSize.height)) }
            }
            if category == .audio || category == .video {
                let info=try await Task.detached { try MediaEngine.inspect(input,token:token) }.value
                try checkGeneration(generation,token:token)
                duration=info.duration;options.end=duration
                if let v=info.video { imageSize=CGSize(width:v.width ?? 100,height:v.height ?? 100);pixelAspect=v.sampleAspectRatio;width=v.width ?? 100;height=v.height ?? 100;frameRate=max(1,v.frameRate ?? 30) }
                if category == .video { let generator=AVAssetImageGenerator(asset:AVURLAsset(url:input));generator.appliesPreferredTrackTransform=true;if let cg=try? generator.copyCGImage(at:.zero,actualTime:nil) { image=NSImage(cgImage:cg,size:.zero) } }
                if audio || video {
                    let prepared=try await withTaskCancellationHandler(operation:{try await MediaPreviewEngine.prepare(input,token:token)},onCancel:{token.cancel()})
                    guard generation==editorGeneration,!token.isCancelled,!Task.isCancelled else { prepared.removeTemporaryFiles();return }
                    player?.pause();if let old=mediaPreviewFolder { try? FileManager.default.removeItem(at:old) };mediaPreviewFolder=prepared.ownedTemporaryDirectory;playbackURL=prepared.playbackURL;playerReachedEnd=false;player=AVPlayer(url:prepared.playbackURL)
                    // Settle on the first frame, so the picture, the playhead and the controls start in step.
                    player?.actionAtItemEnd = .pause;seek(0)
                    if category == .audio,tool != .audioToVideo {
                        let peaks=try await Task.detached { try MediaPreviewEngine.waveformPeaks(input,token:token) }.value
                        try checkGeneration(generation,token:token);waveform=peaks
                        if tool == .audioChannels {
                            let left=try await Task.detached { try MediaPreviewEngine.waveformPeaks(input,channel:0,token:token) }.value
                            try checkGeneration(generation,token:token);leftWaveform=left
                            let right=(info.audio?.channels ?? 1)>1 ? try await Task.detached { try MediaPreviewEngine.waveformPeaks(input,channel:1,token:token) }.value:left
                            try checkGeneration(generation,token:token);rightWaveform=right
                        }
                    }
                }
            }
            if tool == .removeMetadata,inputs.count == 1 {
                let loaded:[String:String]
                if usesImageMetadata { loaded=try await Task.detached { try ImageEngine.readMetadata(input,token:token) }.value }
                else if category == .pdf { let pdf=try PDFEngine.open(input);var values:[String:String]=[:];for (key,value) in pdf.documentAttributes ?? [:] { values[String(describing:key)]=String(describing:value) };loaded=values }
                else { loaded=try await Task.detached { try MediaEngine.readMetadata(input,token:token) }.value }
                try checkGeneration(generation,token:token);metadata=loaded;originalMetadata=loaded
            }
            if tool == .organizePDF { pdfEditor.reset(document:try pdfUnlock.open(input));options.password=pdfUnlock.password;previewError=nil }
            if tool == .frameImage { options.imageFrame = .init() }
            if tool == .createCollage { options.collage = .init() }
            if tool == .audioToVideo { width=1920;height=1080;options.backgroundColor="#000000" }
            if tool == .redactVideo || tool == .redactImage || tool == .editImage || tool == .editVideo { options.backgroundColor="#000000";options.redactionMode="black" }
            if tool == .cropVideo { setCrop(EditRect(x:0,y:0,width:imageSize.width,height:imageSize.height)) }
            if tool == .editAudio { options.audioMode="mute" }
            // Frames start empty: Add frame puts in the frame at the playhead, the first one too.
            if tool == .videoSnapshots { options.snapshotTimes=[] }
            try checkGeneration(generation,token:token);readyToApply=true
            stableOptions=options;history=[]
        } catch {
            if generation==editorGeneration,!token.isCancelled,!Task.isCancelled { previewError=error.localizedDescription }
        }
    }
    func reset() {
        disposeMedia();previewToken=CancellationToken();visualizationToken=CancellationToken()
        isLoading=true;readyToApply=false;inputs=originalInputs;options=OperationOptions()
        pdfEditor.reset();pdfUnlock.reset();selectedSplitClip=nil;aspect="Free";cropInteracting=false;equalClips=2
        width=0;height=0;image=nil;baseImage=nil;imageSize=CGSize(width:100,height:100);pixelAspect=1;previewSize=nil;previewZoom=1;showOriginal=false
        duration=0;frameRate=30;playhead=0;playerReachedEnd=false;playingRange=false;processedPlayback=false;processedDuration=nil
        waveform=[];leftWaveform=[];rightWaveform=[];processedWaveform=nil;playbackURL=nil;visualizationReady=false;processedPreviewBusy=false;visualizationBusy=false;previewError=nil
        metadata=[:];originalMetadata=[:];metadataSearch="";metadataRemoveAll=false;addingMetadataField=false;newMetadataKey="{XMP-dc}.Title";newMetadataValue="";showAllFields=false
        section=initialSection;videoSection=initialVideoSection;audioSection=initialAudioSection;selectedText=nil;canvasSelection=nil;history=[];stableOptions=nil;previewImage=nil;collageThumbnails=[];collageThumbnailInputs=[];collageSelection=nil
        keepRatio=true;annotationKind = .arrow;annotationText="Text";annotationColor=Color(cgColor:ImageEngine.color("#FF3B30"));annotationStroke=3;annotationFont=24;annotationFontFamily="system"
        moreLight=false;moreColor=false;moreDetail=false;showResize=false;showExactCrop=false;detectionNote=nil;detecting=nil;detectProgress=nil;rendering=false
        targetEnabled=false;targetMode="MB";targetValue=1;level = .smaller;lossless=false;compressionSize="original";compressionEstimate=nil;estimateNote=nil
        if tool == .compress {
            let image=category == .image
            level=CompressionLevel(stored:image ? FormatPreferences.shared.imageCompressionStrength:FormatPreferences.shared.videoCompressionStrength)
            compressionSize=image ? FormatPreferences.shared.imageCompressionSize:"original"
        }
        loadRevision=UUID()
    }
    func checkGeneration(_ generation:UUID,token:CancellationToken) throws {
        try Task.checkCancellation();try token.check()
        if generation != editorGeneration { throw CancellationError() }
    }
    /// Saves the result. By default it replaces the original, which goes to the Trash; `copy` keeps the original.
    func apply(joinedSplit:Bool=false,copy:Bool=false) {
        guard canApply else { return }
        let replace=canReplace && !copy
        if tool == .organizePDF { saveOrganizedPDF(replace:replace);return }
        if tool == .compress {
            let result=compressionOptions()
            guard let settings=result.options else { previewError=result.error;return }
            previewError=nil;submitted=true;state.execute(.tool(tool),options:settings,inputs:inputs,replaceOriginals:replace);return
        }
        var applied=options
        if tool == .splitVideo { applied.joinSplitClips=joinedSplit }
        if width>0 { applied.width=width };if height>0 { applied.height=height }
        // An unchanged size is not a resize: the edit keeps every pixel.
        if tool == .editImage,!resized { applied.width=nil;applied.height=nil }
        if [.cropImage,.cropVideo].contains(tool),var crop=applied.crop { crop.width=Double(width);crop.height=Double(height);applied.crop=crop }
        if tool == .cropImage { applied.width=nil;applied.height=nil }
        if tool == .editImage,fullCrop { applied.crop=nil }
        if tool == .editVideo { if fullCrop { applied.crop=nil };applied.width=nil;applied.height=nil }
        if tool == .redactImage || tool == .editImage { var redact=options.imageRedaction ?? ImageRedactionOptions();redact.style=options.redactionMode=="black" ? .solid:options.redactionMode=="pixelate" ? .pixelate:.blur;redact.color=options.backgroundColor;applied.imageRedaction=redact }
        if tool == .removeMetadata {
            applied.metadata=metadata
            if !usesImageMetadata && (category == .audio || category == .video) { for key in originalMetadata.keys where metadata[key]==nil { applied.metadata[key]="" } }
            applied.metadataRemoveAll=metadataRemoveAll
            if inputs.count>1 { applied.metadata=[:];applied.metadataRemoveAll=true }
            if inputs.count>1 { var edit=ImageMetadataOptions();edit.removeAll=true;applied.imageMetadata=edit }
            else if usesImageMetadata { var edit=ImageMetadataOptions();edit.removeAll=metadataRemoveAll;edit.updates=metadata.filter{originalMetadata[$0.key] != $0.value};edit.removals=metadataRemoveAll ? []:originalMetadata.keys.filter{metadata[$0]==nil};applied.imageMetadata=edit }
        }
        previewError=nil;submitted=true;state.execute(.tool(tool),options:applied,inputs:inputs,replaceOriginals:replace)
    }
    func saveOrganizedPDF(replace:Bool) {
        guard canApply,!pdfEditor.pages.isEmpty else { return }
        var settings=options;settings.pdfPageOrder=pdfEditor.sourceIndexes;settings.pdfPageRotations=pdfEditor.rotations
        submitted=true;state.execute(.tool(.organizePDF),options:settings,inputs:inputs,replaceOriginals:replace)
    }
    var previewKey:Data { let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys;var data=(try? encoder.encode(options)) ?? Data();data.append(contentsOf:inputs.map(\.path).joined(separator:"\0").utf8);return data }
    func renderPreview() async {
        guard let baseImage,visual,tool != .cropImage else { return }
        let stages=activeSection?.stages ?? .all
        let generation=editorGeneration,token=previewToken
        do {
            try await Task.sleep(nanoseconds:120_000_000);try Task.checkCancellation()
            var o=options
            if tool == .redactImage || tool == .editImage { var r=o.imageRedaction ?? .init();r.style=o.redactionMode=="black" ? .solid:o.redactionMode=="pixelate" ? .pixelate:.blur;r.color=o.backgroundColor;o.imageRedaction=r }
            let kind=tool,sources=inputs
            let lifting=o.imageFrame?.removeBackground == true && (tool == .frameImage || stages.contains(.background))
            if lifting { rendering=true }
            defer { if generation==editorGeneration,!Task.isCancelled { rendering=false } }
            if kind == .createCollage,collageThumbnailInputs != sources {
                let loaded=try await Task.detached { try sources.map { try CollageCanvas.thumbnail($0) } }.value
                try checkGeneration(generation,token:token);collageThumbnails=loaded;collageThumbnailInputs=sources
            }
            let thumbs=collageThumbnails
            let cg=try await Task.detached { if kind == .createCollage { return try ImageEngine.collageImage(thumbs,settings:o.collage ?? .init()) };if kind == .editImage { return try ImageEngine.photo(baseImage,options:o,stages:stages.subtracting(.resize)) };return try ImageEngine.preview(baseImage,tool:kind,options:o) }.value
            try checkGeneration(generation,token:token);image=NSImage(cgImage:cg,size:.zero);previewImage=cg;previewSize=CGSize(width:cg.width,height:cg.height)
            if lifting { previewError=nil }
        } catch let error as NarError where tool == .frameImage || tool == .editImage {
            // Removing the background can fail on a photo with no clear subject. Say so instead of showing the old preview.
            guard generation==editorGeneration,!Task.isCancelled else { return }
            if case .cancelled=error { return }
            previewError=error.localizedDescription
        } catch { /* A later edit cancels an obsolete preview; Apply reports export errors. */ }
    }
    var annotationStyle:ImageAnnotation {
        var a=ImageAnnotation(kind:annotationKind,rect:.init(x:0,y:0,width:0,height:0));a.text=annotationText;a.color=hex(annotationColor);a.number=options.imageAnnotations.count+1;a.strokeWidth=annotationStroke*markScale;a.fontSize=annotationFont*markScale;a.fontFamily=annotationFontFamily
        return a
    }
    func addAnnotation(_ rect:EditRect,_ points:[ImagePoint]) {
        guard var a=AnnotationDrawing.draft(style:annotationStyle,points:points) else { return }
        if annotationKind == .image { let panel=NSOpenPanel();guard panel.runModal() == .OK else { return };a.imageURL=panel.url }
        options.imageAnnotations.append(a)
        if photoEditor { canvasSelection = .annotation(options.imageAnnotations.count-1) }
    }
    func setCrop(_ rect:EditRect) {
        var r=rect
        // Whole pixels, rounded down, except that floating-point noise just under an
        // integer (a locked ratio's 0.9999999999999999) keeps that integer.
        func pixels(_ v:Double)->Double { let n=v.rounded();return abs(v-n)<1e-6 ? n:v.rounded(.down) }
        r.x=pixels(r.x);r.y=pixels(r.y)
        r.width=max(1,pixels(r.width));r.height=max(1,pixels(r.height))
        options.crop=r;width=Int(r.width);height=Int(r.height)
    }
    func previewChannel(_ channel:Int) {
        guard let input,readyToApply,!isLoading else { return };let settings=options,token=previewToken,generation=editorGeneration,key=previewKey
        previewError=nil
        Task { do {
            let url=try await Task.detached { try MediaEngine.previewChannel(input,channel:channel,options:settings,token:token) }.value
            // A setting changed while the preview was being made: it no longer shows the current settings.
            guard generation==editorGeneration,!token.isCancelled,key==previewKey else { try? FileManager.default.removeItem(at:url.deletingLastPathComponent());return }
            player?.pause();if let old=channelPreviewURL { try? FileManager.default.removeItem(at:old.deletingLastPathComponent()) };channelPreviewURL=url;playerReachedEnd=false;player=AVPlayer(url:url);processedPlayback=true;player?.play()
        } catch { if generation==editorGeneration,!token.isCancelled { previewError=error.localizedDescription } } }
    }
    var mediaShortcutHint:String {
        let fine=video ? "⇧←/→ 1 frame":"⇧←/→ 0.1s"
        let extra=(tool == .trimAudio || tool == .trimVideo) ? " · I/O set range · ⇧Space play range":tool == .splitVideo ? " · M add split":tool == .videoSnapshots ? " · M add frame":""
        return "Space play/pause · ←/→ 1s · \(fine)\(extra)"
    }
    /// Show the frame at the edge being changed, so the out point is as visible as the in point.
    /// Moving the whole range (both edges) keeps the playhead where it is.
    func setTrimRange(_ range:TimeRange) {
        let startMoved=range.start != options.start,endMoved=range.end != (options.end ?? duration)
        options.start=range.start;options.end=range.end
        guard player != nil,!processedPlayback,startMoved != endMoved else { return }
        if isPlaying { player?.pause() }
        seek(startMoved ? range.start:range.end)
    }
    /// Sets the trim start at the playhead (button and I); an end at or before it resets to the full duration.
    func markStart() {
        options.start=min(playhead,max(0,duration-0.01))
        if (options.end ?? duration)<=options.start { options.end=duration }
    }
    /// Sets the trim end at the playhead (button and O); a start at or after it resets to zero.
    func markEnd() {
        options.end=min(duration,max(0.01,playhead))
        if options.start>=(options.end ?? duration) { options.start=0 }
    }
    var canAddSplitPoint:Bool { !processedPlayback && playhead>=0.05 && duration-playhead>=0.05 && !options.splitPoints.contains{abs($0-playhead)<0.05} }
    func addSplitPoint() {
        guard canAddSplitPoint else { return }
        options.equalClips=nil;options.splitPoints.append(playhead);options.splitPoints.sort()
    }
    func handleShortcut(_ command:EditorKeyboardCommand)->Bool {
        guard !isLoading,readyToApply,!state.working else { return false }
        if command == .save { guard canApply else { return false };apply();return true }
        if command == .saveCopy { guard canApply else { return false };apply(copy:true);return true }
        if command == .deleteSelection,videoEditor,let index=selectedTextIndex { options.videoTexts.remove(at:index);selectedText=nil;return true }
        if command == .deleteSelection { guard canvasSelection != nil else { return false };deleteSelection();return true }
        if command == .deselect { guard canvasSelection != nil else { return false };canvasSelection=nil;return true }
        if command == .undo {
            if photoEditor { guard !history.isEmpty else { return false };undoEdit();return true }
            if tool == .annotateImage,!options.imageAnnotations.isEmpty { options.imageAnnotations.removeLast();return true }
            if tool == .redactImage,!options.redactions.isEmpty { options.redactions.removeLast();return true }
            return false
        }
        if command == .confirmCrop { guard isCropTool || (photoEditor && section == .crop),canApply else { return false };apply();return true }
        guard (audio || video),player != nil,!previewBusy else { return false }
        switch command {
        case .togglePlayback: togglePlayback()
        case .nudge(let direction,let fine):
            seek(EditorKeyboardCommand.seekTarget(current:playhead,duration:playbackDuration,direction:direction,fine:fine,video:video,frameRate:frameRate))
        case .beginning: seek(0)
        case .end: seek(playbackDuration)
        case .playRange:
            guard tool == .trimAudio || tool == .trimVideo || videoEditor || audioEditor else { return false };playSelectedRange()
        case .markIn:
            guard tool == .trimAudio || tool == .trimVideo || videoEditor || audioEditor else { return false }
            markStart()
        case .markOut:
            guard tool == .trimAudio || tool == .trimVideo || videoEditor || audioEditor else { return false }
            markEnd()
        case .addMarker:
            guard !processedPlayback else { return false }
            if tool == .splitVideo { addSplitPoint() }
            else if tool == .videoSnapshots { addSnapshot() }
            else { return false }
        case .save,.saveCopy,.confirmCrop,.undo,.deleteSelection,.deselect: break
        }
        return true
    }
    func playSelectedRange() {
        let end=options.end ?? duration
        guard options.start.isFinite,end.isFinite,options.start>=0,end>options.start,end<=duration else {
            previewError="Choose a valid start and end within the file’s duration.";return
        }
        previewError=nil;seek(options.start);playingRange=true;player?.play()
    }
    func updatePlayhead(_ time:Double) {
        guard time.isFinite,!seeking else { return }
        if playingRange,time>=(options.end ?? duration) {
            player?.pause();seek(options.end ?? duration)
        } else { playhead=time }
    }
    func seek(_ value:Double) {
        guard value.isFinite,value>=0,playbackDuration.isFinite else { previewError="Enter a valid time within the file’s duration.";return }
        let time=min(value,max(0,playbackDuration))
        playingRange=false;playerReachedEnd=false;playhead=time
        let revision=UUID();seekRevision=revision
        guard let player else { seeking=false;return }
        seeking=true
        player.seek(to:CMTime(seconds:time,preferredTimescale:60_000),toleranceBefore:.zero,toleranceAfter:.zero) { finished in
            DispatchQueue.main.async {
                guard seekRevision==revision,self.player === player else { return }
                seeking=false
                if finished { playhead=time }
            }
        }
    }
    func togglePlayback() {
        guard let player else { return }
        var ended=playerReachedEnd
        if let end=player.currentItem?.duration.seconds,end.isFinite,player.currentTime().seconds>=end-0.001 { ended=true }
        if player.rate != 0 && !ended { player.pause();return }
        if ended { seek(0) }
        if tool == .changeVideoSpeed { player.currentItem?.audioTimePitchAlgorithm = .spectral;player.rate=Float(options.speed) } else { player.play() }
    }
    func playOriginal(play:Bool=true) { processedPlayback=false;processedWaveform=nil;processedDuration=nil;if let url=playbackURL ?? input { let time=playhead;player?.pause();player=AVPlayer(url:url);seek(time);if play { if time>=duration-0.001 { seek(0) };player?.play() } } }
    func processedPreview() {
        guard let input,readyToApply,!isLoading else { return };var settings=options;let kind=tool,token=previewToken,generation=editorGeneration,key=previewKey
        if kind == .splitVideo { settings.joinSplitClips=true }
        previewError=nil;processedPreviewBusy=true
        Task { do {
            let preview=try await MediaPreviewEngine.processedPreview(kind,input:input,options:settings,token:token)
            guard generation==editorGeneration,!token.isCancelled else { preview.removeTemporaryFiles();return }
            // A setting changed while the preview was being made: it no longer shows the current settings.
            guard key==previewKey else { preview.removeTemporaryFiles();processedPreviewBusy=false;return }
            processedDuration=(try? MediaEngine.inspect(preview.playbackURL).duration)
            player?.pause();if let old=channelPreviewURL { try? FileManager.default.removeItem(at:old.deletingLastPathComponent()) };channelPreviewURL=preview.playbackURL;playerReachedEnd=false;player=AVPlayer(url:preview.playbackURL);processedPlayback=true;player?.play()
            if kind == .normalizeAudio { let url=preview.playbackURL;let peaks=try await Task.detached { try MediaPreviewEngine.waveformPeaks(url,token:token) }.value;try checkGeneration(generation,token:token);if key==previewKey { processedWaveform=peaks } }
        } catch { if generation==editorGeneration,!token.isCancelled { previewError=error.localizedDescription } }
            if generation==editorGeneration,!token.isCancelled { processedPreviewBusy=false }
        }
    }
    var visualizationKey:String { tool == .audioToVideo ? "\(input?.path ?? ""):\(options.visualizationStyle):\(options.visualizationImage?.path ?? ""):\(options.backgroundColor):\(width):\(height)":"" }
    func renderVisualization() async {
        guard tool == .audioToVideo else { return }
        visualizationToken.cancel();let token=CancellationToken(),generation=editorGeneration;visualizationToken=token
        defer { if generation==editorGeneration,visualizationToken === token { visualizationBusy=false } }
        guard let input,width>0,height>0 else { return }
        if options.visualizationStyle == "image",options.visualizationImage == nil { return }
        var settings=options;settings.width=width;settings.height=height
        do {
            try await Task.sleep(nanoseconds:150_000_000);try Task.checkCancellation()
            guard generation==editorGeneration,!token.isCancelled else { return }
            visualizationBusy=true
            let preview=try await withTaskCancellationHandler(operation:{ try await MediaPreviewEngine.visualizationPreview(input,options:settings,token:token) },onCancel:{token.cancel()})
            if Task.isCancelled || token.isCancelled || generation != editorGeneration { preview.removeTemporaryFiles();return }
            player?.pause();if let old=channelPreviewURL { try? FileManager.default.removeItem(at:old.deletingLastPathComponent()) };channelPreviewURL=preview.playbackURL;playerReachedEnd=false;player=AVPlayer(url:preview.playbackURL);playhead=0;visualizationReady=true
        } catch { if generation==editorGeneration,!Task.isCancelled,!token.isCancelled { previewError=error.localizedDescription } }
    }
    func disposeMedia() {
        editorGeneration=UUID();readyToApply=false;seekRevision=UUID();seeking=false;isPlaying=false
        previewToken.cancel();visualizationToken.cancel();player?.pause();player?.replaceCurrentItem(with:nil);player=nil
        if let channelPreviewURL { try? FileManager.default.removeItem(at:channelPreviewURL.deletingLastPathComponent());self.channelPreviewURL=nil }
        if let mediaPreviewFolder { try? FileManager.default.removeItem(at:mediaPreviewFolder);self.mediaPreviewFolder=nil }
    }
    func frame<T>(_ key:WritableKeyPath<ImageFrameOptions,T>)->Binding<T> { Binding(get:{(options.imageFrame ?? .init())[keyPath:key]},set:{var value=options.imageFrame ?? .init();value[keyPath:key]=$0;options.imageFrame=value}) }
    func collage<T>(_ key:WritableKeyPath<CollageOptions,T>)->Binding<T> { Binding(get:{(options.collage ?? .init())[keyPath:key]},set:{var value=options.collage ?? .init();value[keyPath:key]=$0;options.collage=value}) }
    func relative(_ value:Binding<Double>)->Binding<Double> { Binding(get:{value.wrappedValue-1},set:{value.wrappedValue=$0+1}) }
    func number(_ label:String,value:Binding<Int>)->some View { HStack { LText(label);TextField("",value:value,format:.number).textFieldStyle(.roundedBorder).frame(minWidth:60) } }
    func slider(_ title:String,value:Binding<Double>,range:ClosedRange<Double>,unit:String="",reset:Double?=nil)->some View {
        AdjustmentRow(title:title,value:value,range:range,unit:unit,neutral:reset ?? ["Playback speed":1,"Target loudness":-16,"Loudness range":11,"True peak limit":-1.5,"Left volume":1,"Right volume":1,"Padding":160,"Corners":24,"Shadow":24,"Size":3,"Silence threshold":-50][title] ?? 0)
    }
    func colorBinding(_ string:Binding<String>,preservingOpacity:Bool=false)->Binding<Color> {
        Binding(get:{Color(cgColor:ImageEngine.color(string.wrappedValue))},set:{
            string.wrappedValue=preservingOpacity ? ImageColorCodec.backgroundHex(NSColor($0)):hex($0)
        })
    }
    /// Rounds to the nearest byte like the frame/collage pickers; truncating turns a picked 10.99999 into 0A.
    func hex(_ color:Color)->String { String(ImageColorCodec.backgroundHex(NSColor(color)).prefix(7)) }
    func timeLabel(_ time:Double)->String {
        guard time.isFinite,time>=0,time<Double(Int.max) else { return "—" }
        // Round to the displayed millisecond first so 59.9996 carries into the minute.
        let rounded=(time*1000).rounded()/1000
        guard rounded<Double(Int.max) else { return "—" }
        return String(format:"%02ld:%06.3f",Int(rounded)/60,rounded.truncatingRemainder(dividingBy:60))
    }
}

struct WindowCloseButton:NSViewRepresentable {
    final class Coordinator:NSObject { @objc func close(_ sender:NSButton) { sender.window?.close() } }
    func makeCoordinator()->Coordinator { Coordinator() }
    func makeNSView(context:Context)->NSButton {
        // Large enough to hit at once. Esc closes too.
        let symbol=NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:L10n.text("Close"))!.withSymbolConfiguration(.init(pointSize:24,weight:.regular)) ?? NSImage()
        let button=NSButton(image:symbol,target:context.coordinator,action:#selector(Coordinator.close(_:)))
        button.isBordered=false;button.imageScaling = .scaleNone;button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(L10n.text("Close"));button.toolTip=L10n.text("Close (Esc)");return button
    }
    func updateNSView(_ nsView:NSButton,context:Context) { }
}
struct WindowDragRegion:NSViewRepresentable {
    final class DragView:NSView { override func mouseDown(with event:NSEvent) { window?.performDrag(with:event) } }
    func makeNSView(context:Context)->DragView { let view=DragView();view.setAccessibilityElement(false);return view }
    func updateNSView(_ view:DragView,context:Context) { }
}
struct WindowIdentityReader:NSViewRepresentable {
    var onWindow:(ObjectIdentifier)->Void
    final class Reader:NSView {
        var onWindow:((ObjectIdentifier)->Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow();if let window { let id=ObjectIdentifier(window);DispatchQueue.main.async { [weak self] in self?.onWindow?(id) } } }
    }
    func makeNSView(context:Context)->Reader { let view=Reader();view.onWindow=onWindow;return view }
    func updateNSView(_ nsView:Reader,context:Context) { nsView.onWindow=onWindow }
}

struct PlayerView:NSViewRepresentable {
    let player:AVPlayer
    var onTime:(Double)->Void = {_ in}
    var onPlayback:(Bool)->Void = {_ in}
    var hiddenControls=false
    final class Coordinator {
        var player:AVPlayer?
        var token:Any?
        var rateObserver:NSKeyValueObservation?
        var onPlayback:(Bool)->Void = {_ in}
        var onTime:(Double)->Void = {_ in}
        func observe(_ player:AVPlayer,onTime:@escaping(Double)->Void,onPlayback:@escaping(Bool)->Void) {
            self.onPlayback=onPlayback
            if self.player !== player {
                stopObserving();self.player=player
                token=player.addPeriodicTimeObserver(forInterval:CMTime(seconds:1/30,preferredTimescale:600),queue:.main) { [weak self,weak player] time in guard let player,self?.player === player else { return };self?.onTime(time.seconds) }
                rateObserver=player.observe(\.rate,options:[.initial,.new]) { [weak self] player,_ in
                    DispatchQueue.main.async { [weak self] in guard self?.player === player else { return };self?.onPlayback(player.rate != 0) }
                }
            }
            self.onTime=onTime;self.onPlayback=onPlayback
        }
        func stopObserving() {
            if let token { player?.removeTimeObserver(token) }
            rateObserver=nil;token=nil;player=nil;onTime={_ in};onPlayback={_ in}
        }
        deinit { stopObserving() }
    }
    func makeCoordinator()->Coordinator { Coordinator() }
    func makeNSView(context:Context)->AVPlayerView {
        let view=AVPlayerView();view.controlsStyle=hiddenControls ? .none:.inline
        view.player=player;context.coordinator.observe(player,onTime:onTime,onPlayback:onPlayback);return view
    }
    func updateNSView(_ view:AVPlayerView,context:Context) {
        if view.player !== player { view.player=player }
        let style:AVPlayerViewControlsStyle=hiddenControls ? .none:.inline
        if view.controlsStyle != style { view.controlsStyle=style }
        context.coordinator.observe(player,onTime:onTime,onPlayback:onPlayback)
    }
    static func dismantleNSView(_ view:AVPlayerView,coordinator:Coordinator) {
        coordinator.stopObserving();view.player=nil
    }
}

struct AudioWaveformView:View {
    var peaks:[Float];var duration:Double;var current:Double;var selection:TimeRange?;var redactions:[TimeRange];var rangeEnabled:Bool
    var onSeek:(Double)->Void;var onRange:(Double,Double)->Void
    @State var dragging:TimeRange?
    var body:some View {
        GeometryReader { geometry in
            Canvas { context,size in
                let w=size.width/CGFloat(max(1,peaks.count))
                for (i,p) in peaks.enumerated() { let h=max(1,CGFloat(sqrt(abs(p)))*(size.height-12));let rect=CGRect(x:CGFloat(i)*w,y:(size.height-h)/2,width:max(1,w*0.8),height:h);context.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(CGFloat(i)*w<=size.width*current/max(0.01,duration) ? .nar:.secondary.opacity(0.5))) }
                for range in redactions+[selection,dragging].compactMap({$0}) { let rect=CGRect(x:size.width*range.start/max(duration,0.01),y:0,width:size.width*(range.end-range.start)/max(duration,0.01),height:size.height);context.fill(Path(rect),with:.color(.nar.opacity(0.18)));context.stroke(Path(rect),with:.color(.nar),lineWidth:1) }
                let x=size.width*current/max(duration,0.01);var cursor=Path();cursor.move(to:CGPoint(x:x,y:0));cursor.addLine(to:CGPoint(x:x,y:size.height));context.stroke(cursor,with:.color(.primary),lineWidth:1)
            }.background(Color.primary.opacity(0.035)).cornerRadius(8).contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { value in
                let a=max(0,min(duration,value.startLocation.x/geometry.size.width*duration)),b=max(0,min(duration,value.location.x/geometry.size.width*duration))
                if rangeEnabled { dragging=TimeRange(start:min(a,b),end:max(a,b)) } else { onSeek(b) }
            }.onEnded { value in if let range=dragging,range.end-range.start>0.01 { onRange(range.start,range.end) } else { onSeek(max(0,min(duration,value.location.x/geometry.size.width*duration))) };dragging=nil })
        }
    }
}

/// Start/end fields show and accept "mm:ss.000" while still taking plain seconds.
struct MediaTimecodeFormat:ParseableFormatStyle {
    /// Shows seconds as "mm:ss.000", or "h:mm:ss.000" from one hour.
    func format(_ value:Double)->String { MediaTimecode.format(value) }
    /// Reads typed timecodes and plain seconds.
    var parseStrategy:Strategy { Strategy() }
    /// Rejects malformed input so the field keeps its previous value.
    struct Strategy:ParseStrategy {
        /// Returns seconds, or throws when the text is not a valid time.
        func parse(_ value:String) throws->Double {
            guard let seconds=MediaTimecode.parse(value) else { throw CocoaError(.formatting) }
            return seconds
        }
    }
}
