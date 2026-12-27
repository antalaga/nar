import SwiftUI
import AppKit
import NarCore

// The option panels of the photo tools. Each panel has one job and shows the
// controls most people need; the rest sit one click away.
extension ToolEditor {

    // MARK: Compress

    var qualityChoice:Binding<String> {
        Binding(get:{ lossless ? "lossless":level.rawValue },set:{ value in
            if value == "lossless" { lossless=true } else { lossless=false;level=CompressionLevel(rawValue:value) ?? .smaller }
        })
    }
    var compressionControls:some View {
        VStack(alignment:.leading,spacing:26) {
            compressionResult
            PanelSection(title:"Quality") {
                ChipRow(options:[("lossless","Lossless"),("high","High"),("smaller","Smaller"),("smallest","Smallest")],selection:qualityChoice,minimumWidth:70)
                    .disabled(!lossless && targetEnabled && (category == .audio || category == .video))
                LText(qualityNote).font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if !lossless {
                if category == .image {
                    PanelSection(title:"Size") {
                        Picker("Size",selection:$compressionSize) {
                            LText("Original size").tag("original")
                            LText("Large · 2560 px").tag("large");LText("Medium · 1920 px").tag("medium");LText("Small · 1280 px").tag("small")
                            Text(verbatim:"75%").tag("75");Text(verbatim:"50%").tag("50");Text(verbatim:"25%").tag("25")
                            LText("Custom").tag("custom")
                        }.labelsHidden().onChange(of:compressionSize) { setCompressionDimensions($0) }
                        if compressionSize == "custom" { dimensionFields }
                    }
                }
                VStack(alignment:.leading,spacing:10) {
                    Toggle(isOn:$targetEnabled) { LText("Fit a file size").font(.system(size:12)) }.toggleStyle(.switch).controlSize(.small)
                    if targetEnabled {
                        HStack { TextField("Target",value:$targetValue,format:.number).frame(width:90);Picker("Unit",selection:$targetMode) { Text(verbatim:"MB").tag("MB");Text(verbatim:"KB").tag("KB");LText("% smaller").tag("percent") }.labelsHidden().frame(width:110);Spacer() }
                        LText("Nar lowers the quality until the file fits.").font(.system(size:11)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    /// The answer to "how much smaller?", as big as the question deserves.
    var compressionResult:some View {
        let formatter={ (bytes:Int64) in bytes.formatted(.byteCount(style:.file).locale(locale)) }
        let before=totalInputBytes
        return VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline,spacing:10) {
                Text(verbatim:formatter(before)).font(.system(size:15,weight:.medium,design:.rounded)).foregroundStyle(.secondary)
                Image(systemName:"arrow.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                if estimating { ProgressView().controlSize(.small) }
                else if let compressionEstimate,estimateNote == nil { Text(verbatim:(estimateIsExact ? "":"≈ ")+formatter(min(compressionEstimate,before))).font(.system(size:28,weight:.bold,design:.rounded)).tracking(-0.6) }
                else { Text(verbatim:"—").font(.system(size:28,weight:.bold,design:.rounded)).foregroundStyle(.secondary) }
            }
            Group {
                if let estimateNote { LText(estimateNote).foregroundStyle(.orange) }
                else if let compressionEstimate,!estimating {
                    if before>0,compressionEstimate>=before { LText(inputs.count>1 ? "Already small. Nar keeps these files as they are.":"Already small. Nar keeps the file as it is.").foregroundStyle(.secondary) }
                    else if before>0 { Text(verbatim:L10n.text("\((1-Double(compressionEstimate)/Double(before)).formatted(.percent.precision(.fractionLength(0)).locale(locale))) smaller")).fontWeight(.semibold).foregroundStyle(NarPalette.goldInk) }
                }
                else if !estimating,category == .pdf || (targetEnabled && category != .image) { LText("Nar shows the new size after saving.").foregroundStyle(.secondary) }
            }.font(.system(size:12))
            if inputs.count>1 { LText("\(inputs.count) files").font(.system(size:11)).foregroundStyle(.secondary) }
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityElement(children:.combine)
    }
    var qualityNote:String {
        if lossless {
            switch category {
            case .image: return ["png","tif","tiff","bmp"].contains(inputExtension) ? "Every pixel stays the same. Nar packs them tighter and removes metadata.":"This format cannot shrink without loss. Nar removes metadata only."
            case .audio:
                if ["wav","aif","aiff"].contains(inputExtension) { return "Saves as FLAC. The sound stays the same, often at half the size." }
                return inputExtension == "flac" ? "Packs the FLAC tighter and removes tags.":"Removes tags and cover art only. The sound stays the same."
            case .video: return "Keeps the picture and sound as they are. Removes metadata only."
            case .pdf: return "Rewrites the PDF. Images stay as they are."
            default: return ""
            }
        }
        if category == .image,inputExtension == "png" { return "PNG has no quality setting. Choose a smaller size to save space." }
        return level.summary
    }

    // MARK: Crop

    static let flippedRatios=["5:4":"4:5","2:3":"3:2","9:16":"16:9"]
    var cropChoice:Binding<String> {
        Binding(get:{ Self.flippedRatios[aspect] ?? aspect },set:{ aspect=$0;applyAspect() })
    }
    var canFlipRatio:Bool { !["Free","Original","1:1"].contains(aspect) }
    func applyAspect() {
        guard let ratio=cropAspectRatio else { return }
        // Before the first selection, the shape only guides the drag.
        if photoEditor,options.crop == nil || fullCrop { return }
        let w=min(workSize.width,workSize.height*ratio),h=w/ratio
        setCrop(EditRect(x:(workSize.width-w)/2,y:(workSize.height-h)/2,width:w,height:h))
    }
    func flipRatio() {
        let parts=aspect.split(separator:":")
        guard parts.count == 2 else { return }
        aspect="\(parts[1]):\(parts[0])";applyAspect()
    }
    var cropControls:some View {
        VStack(alignment:.leading,spacing:26) {
            if let crop=options.crop {
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:"\(Int(crop.width)) × \(Int(crop.height))").font(.system(size:26,weight:.bold,design:.rounded)).tracking(-0.5).monospacedDigit()
                    if !photoEditor { LText(tool == .cropImage && crop.width == workSize.width && crop.height == workSize.height ? "The whole photo. Drag a corner to start.":"Pixels kept").font(.system(size:12)).foregroundStyle(.secondary) }
                }
            }
            PanelSection(title:"Shape") {
                ChipRow(options:[("Free","Free"),("Original","Original"),("1:1","Square"),("4:5","4:5"),("3:2","3:2"),("16:9","16:9")],selection:cropChoice)
                if canFlipRatio {
                    Button { flipRatio() } label:{ Label { LText(Self.flippedRatios[aspect] == nil ? "Turn to portrait":"Turn to landscape") } icon:{ Image(systemName:"rectangle.portrait.rotate") } }
                }
            }
            if tool == .cropImage,inputs.count>1 { LText("The same crop applies to every photo. It must fit inside each one.").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
            VStack(alignment:.leading,spacing:12) {
                MoreToggle(expanded:$showExactCrop,title:"Exact size")
                if showExactCrop {
                    HStack { number("W",value:cropDimension(width:true));number("H",value:cropDimension(width:false)) }
                    if let crop=options.crop { HStack { number("X",value:Binding(get:{Int(crop.x)},set:{options.crop?.x=Double($0)}));number("Y",value:Binding(get:{Int(crop.y)},set:{options.crop?.y=Double($0)})) } }
                }
            }
            if photoEditor,options.crop == nil { LText("Drag on the photo to choose the area to keep. Then drag an edge or corner to adjust it. Double-click inside to zoom in.").font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
            if photoEditor,!fullCrop { Button { aspect="Free";clearCrop();previewZoom=1 } label:{ LText("Keep the whole photo") } }
            if tool == .cropImage { LText("Drag inside the frame to move it. Hold Shift to keep the shape. Return saves.").font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }

    // MARK: Edit Photo

    /// The photo's size after rotation and crop, before any resize.
    var naturalSize:(width:Int,height:Int) {
        if photoEditor,let crop=options.crop,!fullCrop { return (Int(crop.width),Int(crop.height)) }
        let turned=((abs(options.rotation)/90)%2) == 1
        return turned ? (Int(imageSize.height),Int(imageSize.width)):(Int(imageSize.width),Int(imageSize.height))
    }
    var resized:Bool { width>0 && height>0 && (width != naturalSize.width || height != naturalSize.height) }
    var imageEdited:Bool {
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        let changed=(try? encoder.encode(options.imageAdjustments)) != (try? encoder.encode(ImageAdjustments()))
        return changed || options.rotation%360 != 0 || options.flipHorizontal || resized
    }
    func autoEnhance() {
        guard let baseImage else { return }
        let generation=editorGeneration,source=baseImage
        Task {
            let auto=await Task.detached { ImageEngine.autoAdjustments(source) }.value
            guard generation==editorGeneration else { return }
            var a=options.imageAdjustments
            a.exposure=auto.exposure;a.contrast=auto.contrast;a.highlights=auto.highlights;a.shadows=auto.shadows;a.vibrance=auto.vibrance
            a.temperature=auto.temperature;a.tint=auto.tint
            options.imageAdjustments=a
        }
    }
    /// Width and height. With Keep ratio on, changing one changes the other.
    func resizeBinding(width isWidth:Bool)->Binding<Int> {
        Binding(get:{ isWidth ? width:height },set:{ value in
            guard value>0 else { return }
            if !keepRatio { if isWidth { width=value } else { height=value };return }
            let natural=naturalSize,ratio=Double(natural.height)/Double(max(1,natural.width))
            if isWidth { width=value;height=max(1,Int((Double(value)*ratio).rounded())) }
            else { height=value;width=max(1,Int((Double(value)/ratio).rounded())) }
        })
    }
    var adjustControls:some View {
        VStack(alignment:.leading,spacing:24) {
            Button { autoEnhance() } label:{ Label { LText("Auto") } icon:{ Image(systemName:"wand.and.stars") } }
                .buttonStyle(NarButtonStyle(.secondary)).help(L10n.text("Let Nar fix the light and color"))
                .accessibilityIdentifier("PhotoAdjustAuto")
            PanelSection(title:"Light") {
                slider("Exposure",value:$options.imageAdjustments.exposure,range:-3...3,unit:"EV")
                slider("Contrast",value:relative($options.imageAdjustments.contrast),range:-1...1)
                slider("Highlights",value:$options.imageAdjustments.highlights,range:-1...1)
                slider("Shadows",value:$options.imageAdjustments.shadows,range:-1...1)
                if moreLight {
                    slider("Brightness",value:$options.imageAdjustments.brightness,range:-1...1)
                    slider("Whites",value:$options.imageAdjustments.whites,range:-1...1)
                    slider("Blacks",value:$options.imageAdjustments.blacks,range:-1...1)
                    slider("Gamma",value:relative($options.imageAdjustments.gamma),range:-0.8...2)
                }
                MoreToggle(expanded:$moreLight)
            }
            PanelSection(title:"Color") {
                slider("Saturation",value:relative($options.imageAdjustments.saturation),range:-1...1)
                slider("Warmth",value:$options.imageAdjustments.temperature,range:-1...1)
                slider("Tint",value:$options.imageAdjustments.tint,range:-1...1)
                if moreColor {
                    slider("Vibrance",value:$options.imageAdjustments.vibrance,range:-1...1)
                    slider("Hue",value:$options.imageAdjustments.hue,range:-180...180,unit:"°")
                }
                MoreToggle(expanded:$moreColor)
            }
            PanelSection(title:"Detail") {
                slider("Sharpen",value:$options.imageAdjustments.sharpen,range:0...2)
                slider("Vignette",value:$options.imageAdjustments.vignette,range:0...2)
                if moreDetail {
                    slider("Clarity",value:$options.imageAdjustments.clarity,range:0...1)
                    slider("Texture",value:$options.imageAdjustments.texture,range:-1...1)
                    slider("Dehaze",value:$options.imageAdjustments.dehaze,range:0...1)
                    slider("Noise reduction",value:$options.imageAdjustments.noiseReduction,range:0...1)
                    slider("Grain",value:$options.imageAdjustments.grain,range:0...1)
                    slider("Fade",value:$options.imageAdjustments.fade,range:0...1)
                    slider("Blur",value:$options.imageAdjustments.blur,range:0...30,unit:"px")
                }
                MoreToggle(expanded:$moreDetail)
            }
        }
    }

    // MARK: Annotate

    static let annotationTools:[(kind:ImageAnnotationKind,label:String,symbol:String)]=[
        (.arrow,"Arrow","arrow.up.right"),(.line,"Line","line.diagonal"),(.rectangle,"Box","rectangle"),(.ellipse,"Circle","circle"),
        (.freehand,"Pen","scribble"),(.highlight,"Highlighter","highlighter"),(.text,"Text","textformat"),(.callout,"Speech bubble","text.bubble"),
        (.number,"Step number","1.circle"),(.magnifier,"Magnifier","plus.magnifyingglass")
    ]
    static let markColors=["#FF3B30","#FF9500","#FFCC00","#34C759","#0A84FF","#1C1C1E","#FFFFFF"]
    var annotationUsesText:Bool { [.text,.callout].contains(markKind) }
    var annotationControls:some View {
        VStack(alignment:.leading,spacing:24) {
            PanelSection(title:"Tool") {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:5),spacing:6) {
                    ForEach(Self.annotationTools,id:\.label) { item in
                        PaletteButton(label:item.label,symbol:item.symbol,selected:selectedMark == nil && annotationKind == item.kind) { annotationKind=item.kind;canvasSelection=nil }
                    }
                }
            }
            PanelSection(title:"Color") {
                HStack(spacing:2) {
                    ForEach(Self.markColors,id:\.self) { value in
                        Swatch(label:value,selected:hex(markColor.wrappedValue) == value,action:{ markColor.wrappedValue=Color(cgColor:ImageEngine.color(value)) }) { Color(cgColor:ImageEngine.color(value)) }
                    }
                    ColorPicker("Custom color",selection:markColor,supportsOpacity:false).labelsHidden().padding(.leading,4)
                }
            }
            if markKind != .number {
                PanelSection(title:"Size") {
                    if annotationUsesText { slider("Size",value:scaledMarkSize(\.fontSize,default:$annotationFont),range:4...160,reset:24) }
                    else { slider("Size",value:scaledMarkSize(\.strokeWidth,default:$annotationStroke),range:1...40,reset:3) }
                }
            }
            if annotationUsesText {
                PanelSection(title:"Font") {
                    LText("Click the photo to add text, then type. Double-click a text to change it.").font(.system(size:11)).foregroundStyle(.secondary)
                    Picker("Font",selection:markValue(\.fontFamily,default:$annotationFontFamily)) { LText("System").tag("system");LText("Rounded").tag("rounded");LText("Serif").tag("serif");LText("Monospaced").tag("monospaced") }.labelsHidden()
                }
            }
            PanelSection(title:"Marks",trailing:options.imageAnnotations.isEmpty ? "None yet":"\(options.imageAnnotations.count)") {
                HStack {
                    if selectedMark != nil { Button { deleteSelection() } label:{ Label { LText("Delete") } icon:{ Image(systemName:"trash") } }.help(L10n.text("Remove the selected mark (Delete)")) }
                    if !photoEditor { Button { if !options.imageAnnotations.isEmpty { options.imageAnnotations.removeLast() } } label:{ Label { LText("Undo") } icon:{ Image(systemName:"arrow.uturn.backward") } }.help(L10n.text("Remove the last mark (⌘Z)")) }
                    Button { options.imageAnnotations=[];canvasSelection=nil } label:{ LText("Clear all") }
                }.disabled(options.imageAnnotations.isEmpty)
            }
        }
    }

    // MARK: Add Background

    struct Backdrop:Identifiable { let id:String;let label:String;let backdrop:ImageBackdrop;let color:String;var gradient:[String]=[] }
    static let backdrops:[Backdrop]=[
        Backdrop(id:"clear",label:"Transparent",backdrop:.solid,color:"#FFFFFF00"),
        Backdrop(id:"white",label:"White",backdrop:.solid,color:"#FFFFFF"),
        Backdrop(id:"black",label:"Black",backdrop:.solid,color:"#000000"),
        Backdrop(id:"sand",label:"Sand",backdrop:.solid,color:"#EFE6DA"),
        Backdrop(id:"sky",label:"Sky",backdrop:.solid,color:"#D7E6F5"),
        Backdrop(id:"sunset",label:"Sunset",backdrop:.gradient,color:"#FFFFFF",gradient:["#FF6B79","#FFD85C","#895CE0"]),
        Backdrop(id:"ocean",label:"Ocean",backdrop:.gradient,color:"#FFFFFF",gradient:["#4B79A1","#283E51"]),
        Backdrop(id:"mint",label:"Mint",backdrop:.gradient,color:"#FFFFFF",gradient:["#A8FF78","#78FFD6"])
    ]
    func isSelected(_ preset:Backdrop)->Bool {
        let f=options.imageFrame ?? .init()
        guard f.backdrop == preset.backdrop else { return false }
        return preset.backdrop == .gradient ? f.gradientColors == preset.gradient:f.backgroundColor.uppercased() == preset.color.uppercased()
    }
    func choose(_ preset:Backdrop) {
        var f=options.imageFrame ?? .init();f.backdrop=preset.backdrop;f.backgroundColor=preset.color
        if !preset.gradient.isEmpty { f.gradientColors=preset.gradient }
        options.imageFrame=f
    }
    func chooseBackgroundImage() {
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image]
        if panel.runModal() == .OK { var f=options.imageFrame ?? .init();f.backgroundImage=panel.url;f.backdrop = .image;options.imageFrame=f }
    }
    var frameRatio:Binding<String> {
        Binding(get:{
            guard let ratio=options.imageFrame?.aspectRatio else { return "Auto" }
            return ["1:1":1.0,"4:5":0.8,"16:9":16.0/9,"9:16":9.0/16].first { abs($0.value-ratio)<0.001 }?.key ?? "Auto"
        },set:{ key in
            var f=options.imageFrame ?? .init();let a=key.split(separator:":").compactMap{Double($0)};f.aspectRatio=a.count==2 ? a[0]/a[1]:nil;options.imageFrame=f
        })
    }
    var frameControls:some View {
        let removing=options.imageFrame?.removeBackground == true
        return VStack(alignment:.leading,spacing:24) {
            if ImageEngine.canRemoveBackground {
                PanelSection(title:"Original background") {
                    ChipRow(options:[(false,"Keep"),(true,"Remove")],selection:Binding(get:{ removing },set:{ remove in
                        // Removing alone keeps only the subject, on a clear background.
                        if options.imageFrame == nil { guard remove else { return };var f=ImageFrameOptions();f.backgroundColor="#FFFFFF00";f.padding=0;f.shadowRadius=0;f.removeBackground=true;options.imageFrame=f;return }
                        options.imageFrame?.removeBackground=remove
                    }),minimumWidth:100)
                    if removing,rendering { LText("Finding the subject…").font(.system(size:11)).foregroundStyle(.secondary) }
                }
            }
            PanelSection(title:"New background") {
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(34),spacing:4),count:8),alignment:.leading,spacing:6) {
                    ForEach(Self.backdrops) { preset in
                        Swatch(label:preset.label,selected:isSelected(preset),action:{ choose(preset) }) {
                            if preset.id == "clear" { Checkerboard() }
                            else if preset.backdrop == .gradient { LinearGradient(colors:preset.gradient.map{Color(cgColor:ImageEngine.color($0))},startPoint:.topLeading,endPoint:.bottomTrailing) }
                            else { Color(cgColor:ImageEngine.color(preset.color)) }
                        }
                    }
                }
                HStack(spacing:10) {
                    ColorPicker(selection:colorBinding(frame(\.backgroundColor),preservingOpacity:true)) { LText("Color") }.onChange(of:options.imageFrame?.backgroundColor) { _ in if options.imageFrame?.backdrop == .gradient { var f=options.imageFrame ?? .init();f.backdrop = .solid;options.imageFrame=f } }
                    Button { chooseBackgroundImage() } label:{ Label { LText(options.imageFrame?.backdrop == .image ? "Change image…":"Image…") } icon:{ Image(systemName:"photo") } }
                }
                if options.imageFrame?.backdrop == .image { slider("Blur",value:frame(\.backgroundBlur),range:0...60) }
            }
            if photoEditor,options.imageFrame != nil {
                Button { options.imageFrame=nil;previewError=nil } label:{ Label { LText("No background") } icon:{ Image(systemName:"xmark.circle") } }
            }
            PanelSection(title:"Layout") {
                ChipRow(options:[("Auto","Auto"),("1:1","Square"),("4:5","4:5"),("16:9","16:9"),("9:16","9:16")],selection:frameRatio,minimumWidth:52)
                slider("Padding",value:Binding(get:{Double(options.imageFrame?.padding ?? 160)},set:{var f=options.imageFrame ?? .init();f.padding=Int($0);options.imageFrame=f}),range:0...400,unit:"px")
                if !removing { slider("Corners",value:frame(\.cornerRadius),range:0...100,unit:"px") }
                slider("Shadow",value:frame(\.shadowRadius),range:0...80,unit:"px")
            }
        }
    }

    // MARK: Redact

    static let noneFound:[ImageEngine.RedactionTarget:String]=[.faces:"No faces found.",.sensitive:"No private details found.",.text:"No text found.",.codes:"No codes found."]
    /// Video: reads frames across the whole video and hides each find for the time it is on screen.
    func detectInVideo(_ target:ImageEngine.RedactionTarget) {
        guard let input,readyToApply,!isLoading,detecting == nil,duration>0 else { return }
        let generation=editorGeneration,token=previewToken,size=imageSize,length=duration
        detecting=target;detectionNote=nil;previewError=nil;detectProgress=0
        Task {
            do {
                let found=try await Task.detached(priority:.userInitiated) {
                    try await MediaEngine.detectRedactions(input,target:target,videoSize:size,duration:length,token:token) { value in Task { @MainActor in detectProgress=value } }
                }.value
                try checkGeneration(generation,token:token)
                options.videoRedactions += found;options.redactions += found.map(\.rect)
                detectionNote=found.isEmpty ? Self.noneFound[target]:found.count == 1 ? "Hid 1 area.":"Hid \(found.count) areas."
            } catch { if generation==editorGeneration,!token.isCancelled,!(error is CancellationError) { previewError=ErrorText.plain(error,file:input) } }
            if generation==editorGeneration { detecting=nil;detectProgress=nil }
        }
    }
    func detect(_ target:ImageEngine.RedactionTarget) {
        if category == .video { detectInVideo(target);return }
        guard let baseImage,readyToApply,!isLoading,detecting == nil else { return }
        let generation=editorGeneration,token=previewToken,source=baseImage,settings=options,rotated=photoEditor
        detecting=target;detectionNote=nil;previewError=nil
        Task {
            do {
                // Edit Photo keeps areas in the pixels of the rotated photo, so look there.
                let regions=try await Task.detached { try ImageEngine.redactionRegions(rotated ? ImageEngine.photo(source,options:settings,stages:[]):source,target:target) }.value
                try checkGeneration(generation,token:token)
                let added=regions.map(\.rect).filter { !options.redactions.contains($0) }
                options.redactions += added
                detectionNote=added.isEmpty ? Self.noneFound[target]:added.count == 1 ? "Hid 1 area.":"Hid \(added.count) areas."
            } catch { if generation==editorGeneration,!token.isCancelled { previewError=ErrorText.plain(error,file:input) } }
            if generation==editorGeneration { detecting=nil }
        }
    }
    func detectButton(_ target:ImageEngine.RedactionTarget,_ label:String,_ symbol:String)->some View {
        Button { detect(target) } label:{
            HStack(spacing:8) {
                if detecting == target { ProgressView().controlSize(.small).frame(width:16) } else { Image(systemName:symbol).frame(width:16) }
                LText(label).lineLimit(1);Spacer(minLength:0)
            }.frame(maxWidth:.infinity)
        }.disabled(detecting != nil)
    }
    /// Solid starts fully opaque. Blur and pixelate start strong enough to hide text.
    static let redactionColors=["#000000","#FFFFFF","#8E8E93","#FF3B30","#FF9500","#FFCC00","#34C759","#0A84FF"]
    static func defaultStrength(_ mode:String)->Double { mode == "black" ? 100:70 }
    var redactionControls:some View {
        VStack(alignment:.leading,spacing:26) {
            PanelSection(title:"Find and hide") {
                LazyVGrid(columns:[GridItem(.flexible(),spacing:8),GridItem(.flexible(),spacing:8)],spacing:8) {
                    // On video only faces are found reliably, so only Faces is offered there.
                    if category != .video { detectButton(.sensitive,"Private details","creditcard") }
                    detectButton(.faces,"Faces","face.smiling")
                    if category != .video {
                        detectButton(.text,"All text","text.alignleft")
                        detectButton(.codes,"QR and barcodes","qrcode")
                    }
                }
                if let detectProgress { HStack { ProgressView(value:detectProgress).tint(.nar);Text(detectProgress,format:.percent.precision(.fractionLength(0))).font(.system(size:11).monospacedDigit()).foregroundStyle(.secondary) } }
                else if let detectionNote { LText(detectionNote).font(.system(size:11)).foregroundStyle(NarPalette.goldInk).fixedSize(horizontal:false,vertical:true) }
            }
            PanelSection(title:"Style") {
                ChipRow(options:[("black","Solid"),("pixelate","Pixelate"),("blur","Blur")],selection:Binding(get:{ options.redactionMode },set:{ mode in
                    guard mode != options.redactionMode else { return }
                    options.redactionMode=mode;options.redactionStrength=Self.defaultStrength(mode)
                })).help(L10n.text("For text, Solid at full strength is safest. Blur and pixelate can sometimes be reversed."))
                slider("Strength",value:Binding(get:{ options.redactionStrength ?? Self.defaultStrength(options.redactionMode) },set:{ options.redactionStrength=$0.rounded() }),range:0...100,reset:Self.defaultStrength(options.redactionMode))
                if options.redactionMode == "black" {
                    HStack(spacing:2) {
                        ForEach(Self.redactionColors,id:\.self) { value in
                            Swatch(label:value,selected:options.backgroundColor.uppercased() == value,action:{ options.backgroundColor=value }) { Color(cgColor:ImageEngine.color(value)) }
                        }
                        ColorPicker("Custom color",selection:colorBinding($options.backgroundColor),supportsOpacity:false).labelsHidden().padding(.leading,4)
                    }
                }
            }
            if category != .video {
            PanelSection(title:"Areas",trailing:options.redactions.isEmpty ? "None yet":"\(options.redactions.count)") {
                HStack {
                    if selectedArea != nil { Button { deleteSelection() } label:{ Label { LText("Delete") } icon:{ Image(systemName:"trash") } }.help(L10n.text("Remove the selected area (Delete)")) }
                    if !photoEditor { Button { if !options.redactions.isEmpty { options.redactions.removeLast() } } label:{ Label { LText("Undo") } icon:{ Image(systemName:"arrow.uturn.backward") } }.help(L10n.text("Remove the last area (⌘Z)")) }
                    Button { options.redactions=[];detectionNote=nil;canvasSelection=nil } label:{ LText("Clear all") }
                }.disabled(options.redactions.isEmpty)
            }
            }
        }
    }

    // MARK: Metadata

    var hasLocation:Bool { metadata.keys.contains { $0.localizedCaseInsensitiveContains("gps") } }
    var locationText:String? {
        func coordinate(_ key:String,_ positive:String,_ negative:String)->String? {
            guard let raw=metadata["{GPS}.\(key)"],let value=Double(raw) else { return nil }
            let ref=metadata["{GPS}.\(key)Ref"] ?? positive
            return "\(value.formatted(.number.precision(.fractionLength(4))))° \(ref == negative ? negative:positive)"
        }
        guard let lat=coordinate("Latitude","N","S"),let lon=coordinate("Longitude","E","W") else { return hasLocation ? L10n.text("Included"):nil }
        return "\(lat), \(lon)"
    }
    var mapURL:URL? {
        guard var lat=metadata["{GPS}.Latitude"].flatMap(Double.init),var lon=metadata["{GPS}.Longitude"].flatMap(Double.init) else { return nil }
        if metadata["{GPS}.LatitudeRef"] == "S" { lat = -lat };if metadata["{GPS}.LongitudeRef"] == "W" { lon = -lon }
        return DefaultApps.mapURL(latitude:lat,longitude:lon)
    }
    var cameraText:String? {
        let make=metadata["{TIFF}.Make"]?.trimmingCharacters(in:.whitespaces) ?? "",model=metadata["{TIFF}.Model"]?.trimmingCharacters(in:.whitespaces) ?? ""
        if model.isEmpty { return make.isEmpty ? nil:make }
        return make.isEmpty || model.localizedCaseInsensitiveContains(make) ? model:"\(make) \(model)"
    }
    var takenText:String? {
        guard let raw=metadata["{Exif}.DateTimeOriginal"] ?? metadata["{TIFF}.DateTime"] else { return nil }
        let reader=DateFormatter();reader.locale=Locale(identifier:"en_US_POSIX");reader.dateFormat="yyyy:MM:dd HH:mm:ss"
        guard let date=reader.date(from:raw) else { return raw }
        return date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(locale))
    }
    func removeLocation() { metadata=metadata.filter { !$0.key.localizedCaseInsensitiveContains("gps") } }
    func shareRow(_ symbol:String,_ title:String,_ value:String?,accent:Bool=false)->some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Image(systemName:symbol).font(.system(size:12)).foregroundStyle(accent && value != nil ? NarPalette.goldInk:Color.secondary).frame(width:18)
            LText(title).font(.system(size:12)).foregroundStyle(.secondary).frame(width:64,alignment:.leading)
            if let value { Text(verbatim:value).font(.system(size:12,weight:.medium)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
            else { LText("Not included").font(.system(size:12)).foregroundStyle(.tertiary) }
            Spacer(minLength:0)
        }
    }
    var photoPrivacy:some View {
        PanelSection(title:"What this photo shares") {
            if metadataRemoveAll {
                LText("Nothing. Nar removes every field. The picture stays the same.").font(.system(size:13,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                Button { metadata=originalMetadata;metadataRemoveAll=false } label:{ LText("Keep the metadata") }
            } else {
                VStack(alignment:.leading,spacing:9) {
                    shareRow("location.fill","Location",locationText,accent:true)
                    shareRow("camera","Camera",cameraText)
                    shareRow("calendar","Taken",takenText)
                }
                HStack(spacing:8) {
                    if hasLocation { Button { removeLocation() } label:{ Label { LText("Remove location") } icon:{ Image(systemName:"location.slash") } } }
                    Button { metadata=[:];metadataRemoveAll=true } label:{ LText("Remove all") }.disabled(metadata.isEmpty)
                    if let mapURL,hasLocation { Spacer();Button { NSWorkspace.shared.open(mapURL) } label:{ LText("Show on map") }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                }
            }
        }
    }
    var metadataFields:some View {
        VStack(alignment:.leading,spacing:12) {
            if metadata.isEmpty,!metadataRemoveAll { LText("This file has no readable metadata.").font(.callout).foregroundStyle(.secondary) }
            else if removedCount>0,!metadataRemoveAll { LText("\(removedCount) of \(originalMetadata.count) fields will be removed.").font(.caption).foregroundStyle(NarPalette.goldInk) }
            if !metadata.isEmpty { TextField("Search",text:$metadataSearch) }
            ForEach(metadataGroups,id:\.self) { group in
                VStack(alignment:.leading,spacing:8) {
                    Text(verbatim:group).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary)
                    ForEach(visibleMetadata.filter{metadataGroup($0)==group},id:\.self) { key in HStack(alignment:.top) {
                        Text(key.split(separator:".").last.map(String.init) ?? key).font(.caption).frame(width:120,alignment:.leading).textSelection(.enabled).help(key)
                        if isGIFMetadata || (usesImageMetadata && !ImageMetadataEngine.isWritable(key)) { Text(metadata[key] ?? "").font(.caption).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) }
                        else { TextField("Value",text:Binding(get:{metadata[key] ?? ""},set:{metadata[key]=$0})).textFieldStyle(.roundedBorder) }
                        if !isGIFMetadata { Button { metadata.removeValue(forKey:key) } label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("Remove this field")) }
                    } }
                }
            }
            HStack {
                if !usesImageMetadata || isGIFMetadata { Button("Remove all") { metadata=[:];metadataRemoveAll=true }.disabled(metadata.isEmpty) }
                Spacer()
                if !isGIFMetadata { Button("Add field") { newMetadataKey=category == .image ? "{XMP-dc}.Title":category == .pdf ? "Title":"file:title";newMetadataValue="";addingMetadataField=true }.popover(isPresented:$addingMetadataField) {
                    VStack(alignment:.leading,spacing:12) { LText("Add a field").font(.headline);TextField("Field",text:$newMetadataKey);TextField("Value",text:$newMetadataValue);Button("Add") { metadata[newMetadataKey]=newMetadataValue;addingMetadataField=false }.disabled(newMetadataKey.isEmpty || (usesImageMetadata && !ImageMetadataEngine.isWritable(newMetadataKey))) }.padding(18).frame(width:300)
                } }
            }
            if isGIFMetadata { LText("Frame timing and repeat count stay the same.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    var singleMetadataControls:some View {
        VStack(alignment:.leading,spacing:26) {
            if usesImageMetadata && !isGIFMetadata {
                photoPrivacy
                if !metadataRemoveAll,!metadata.isEmpty {
                    VStack(alignment:.leading,spacing:12) {
                        MoreToggle(expanded:$showAllFields,title:"All \(metadata.count) fields")
                        if showAllFields { metadataFields }
                    }
                }
            } else { metadataFields }
        }
    }
}
