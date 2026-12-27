import AppKit
import SwiftUI
import PDFKit
import NarCore

struct UIAuditOptions {
    static let scenes=["download","settings.general","settings.wheel","settings.formats","settings.ai","settings.about","chat.setup","chat.conversation","wheel.pdf-multiple","editor.crop-image","editor.annotate-image","editor.frame-image"]
    var output:URL
    // One array of arrays: Xcode 16 cannot check a long chain of + in time.
    static let supportedScenes:[String]=[scenes,photoScenes,videoScenes,wheelScenes,textScenes,otherScenes].flatMap { $0 }
    static let otherScenes:[String]=["pdf.password","jobs.queue","editor.audio","setup.tools","wheel.windows","wheel.text","wheel.web","wheel.folder","folder.metadata"]
    /// The four text windows with a sample answer. They do not use an AI service.
    static let textScenes:[String]=TextAction.allCases.map { "text."+$0.rawValue }+["text.correct-clean","text.correct-style","text.error"]
    /// The wheel for one photo with each group open and one slice lit, for the README.
    static let wheelScenes=["wheel.convert","wheel.change","wheel.send","wheel.info"]
    /// Review scenes for the photo tools; run them with --scenes.
    static let photoScenes=["editor.collage","editor.edit-image","editor.redact-image","editor.compress-image","editor.metadata-image","reader.text"]
    /// Review scenes for the video tools. They need ffmpeg to make the sample video.
    static let videoScenes:[String]=["editVideo","trimVideo","cropVideo","redactVideo","splitVideo","videoSnapshots","changeVideoSpeed","compress","removeMetadata","muteVideo"].map { "editor.video-"+$0 }
    var scenes=Self.scenes
    var appearances=["light","dark"]
    var languages=["en"]
    var hold=false
    init(arguments:[String])throws {
        guard let start=arguments.firstIndex(of:"--ui-audit"),start+1<arguments.count,!arguments[start+1].hasPrefix("--") else {throw UIAuditError("Use --ui-audit OUTPUT [--scenes scene,...] [--appearance light|dark|both] [--language en] [--hold]")}
        output=URL(fileURLWithPath:arguments[start+1],isDirectory:true).standardizedFileURL
        var index=start+2
        while index<arguments.count {
            let key=arguments[index];index+=1
            if key=="--hold" {hold=true;continue}
            guard index<arguments.count else{throw UIAuditError("Missing value for "+key)}
            let value=arguments[index];index+=1
            switch key {
            case "--scenes":scenes=value.split(separator:",").map(String.init);guard !scenes.isEmpty,Set(scenes).count==scenes.count,scenes.allSatisfy(Self.supportedScenes.contains) else{throw UIAuditError("Unknown or repeated audit scene. Supported: "+Self.scenes.joined(separator:","))}
            case "--appearance":guard ["light","dark","both"].contains(value) else{throw UIAuditError("Appearance must be light, dark or both")};appearances=value=="both" ? ["light","dark"]:[value]
            case "--language":guard AppLocalization.supportedLanguages.contains(value) || value=="both" else{throw UIAuditError("Language must be en or both")};languages=["en"]
            default:throw UIAuditError("Unknown audit argument: "+key)
            }
        }
    }
}
struct UIAuditError:LocalizedError { let message:String;init(_ message:String){self.message=message};var errorDescription:String?{message} }

/// An explicit, isolated review mode. It never starts the production delegate,
/// global hotkeys, window manager, updater or clipboard import path.
@MainActor final class UIAudit:NSObject,NSApplicationDelegate {
    let options:UIAuditOptions
    private var window:NSWindow?
    private var records:[[String:Any]]=[]
    private var fixtureRoot:URL?
    private var suites:Set<String>=[]
    private var observedPreferences:[String:String]=[:]
    private var originalArguments:[String:Any]?
    private var outputPrepared=false
    private var finished=false
    private var successful=false
    private var validatorChecks:[String]=[]
    private var fixtures:[String:URL]=[:]
    init(options:UIAuditOptions){self.options=options}
    func applicationDidFinishLaunching(_ notification:Notification) {
        setvbuf(stdout,nil,_IOLBF,0)
        Task {
            do {try await run()}catch{records.append(["scene":"setup","status":"failed","issues":[error.localizedDescription]])}
            successful=records.count==options.scenes.count*options.appearances.count*options.languages.count && records.allSatisfy{($0["status"] as? String)=="captured"}
            if outputPrepared {
                do {try writeManifest()}catch{successful=false;fputs("UI audit manifest could not be saved.\n",stderr)}
            }else{fputs("UI audit output was not prepared; no manifest was written.\n",stderr)}
            finished=true
            print("UI_AUDIT "+(successful ? "PASS":"FAIL")+" "+options.output.path)
            if !options.hold || window==nil {NSApp.terminate(nil)}
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {finished}
    func applicationWillTerminate(_ notification:Notification) {
        window?.close()
        for suite in suites {UserDefaults.standard.removePersistentDomain(forName:suite)}
        suites.removeAll()
        if let originalArguments {UserDefaults.standard.setVolatileDomain(originalArguments,forName:UserDefaults.argumentDomain)}
        if let fixtureRoot {try? FileManager.default.removeItem(at:fixtureRoot)}
        if !successful {exit(1)}
    }
    private func prepareOutput()throws {
        let manager=FileManager.default,marker=options.output.appendingPathComponent(".nar-ui-audit")
        if manager.fileExists(atPath:options.output.path),!manager.fileExists(atPath:marker.path) {
            let entries=try manager.contentsOfDirectory(atPath:options.output.path)
            guard entries.isEmpty else{throw UIAuditError("Choose an empty output directory; UI audit will not overwrite unrelated files.")}
        }
        try manager.createDirectory(at:options.output,withIntermediateDirectories:true)
        try Data("Nar UI audit v1\n".utf8).write(to:marker,options:.atomic)
        outputPrepared=true
    }
    private func makeFixtures()throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("Nar-UIAudit-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true);fixtureRoot=directory
        let imageURL=directory.appendingPathComponent("İstanbul – uzun dosya adı ve görsel örneği 🍐.png")
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:640,pixelsHigh:400,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:640*4,bitsPerPixel:32)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        NSColor(calibratedRed:0.16,green:0.30,blue:0.21,alpha:1).setFill();NSBezierPath(rect:NSRect(x:0,y:0,width:640,height:400)).fill()
        NSColor(calibratedRed:0.89,green:0.72,blue:0.35,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:40,y:50,width:300,height:230),xRadius:24,yRadius:24).fill();NSGraphicsContext.restoreGraphicsState()
        guard let data=bitmap.representation(using:.png,properties:[:])else{throw UIAuditError("Image fixture could not be generated")};try data.write(to:imageURL)
        // Exercise the combined reader with text and two different code types.
        let reader = options.scenes.contains("reader.text")
        func symbol(_ name: String, _ payload: String, _ scale: CGFloat) -> NSImage? {
            guard reader, let filter = CIFilter(name: name) else { return nil }
            filter.setValue(Data(payload.utf8), forKey: "inputMessage")
            guard let ci = filter.outputImage?.transformed(by: .init(scaleX: scale, y: scale)),
                  let cg = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
            return NSImage(cgImage: cg, size: ci.extent.size)
        }
        let qr = symbol("CIQRCodeGenerator", "https://example.com/menu", 6)
        let bars = symbol("CICode128BarcodeGenerator", "NAR12345", 2)

        let note=NSImage(size:NSSize(width:720,height:480),flipped:true) { rect in
            NSColor.white.setFill();rect.fill()
            let lines=[("Nar Coffee Roasters",30.0,NSFont.Weight.bold),("Receipt 2026-11-29 · Table 4",18,.regular),("2 × Flat white   9.00",20,.regular),("1 × Pear tart   6.50",20,.regular),("Total   15.50",24,.semibold),("Questions? hello@example.com",18,.regular),("Order again at https://example.com",18,.regular)]
            qr?.draw(in: CGRect(x: 475, y: 30, width: 168, height: 168), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            bars?.draw(in: CGRect(x: 416, y: 220, width: 290, height: 100), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            var y=40.0
            for (text,size,weight) in lines { (text as NSString).draw(at:NSPoint(x:48,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:NSColor.black]);y += size*2 }
            return true
        }
        if let tiff=note.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) { let url=directory.appendingPathComponent("Receipt.png");try png.write(to:url);fixtures["text-image"]=url }
        let textURL=directory.appendingPathComponent("Türkçe notlar – kaynak dosya.txt");try "Nar audit fixture · ıİşğü 🍐\nOriginal files stay intact.".write(to:textURL,atomically:true,encoding:.utf8)
        for number in 1...2 {
            let pdf=PDFDocument();for _ in 0..<2 {guard let page=PDFPage(image:NSImage(data:data)!)else{throw UIAuditError("PDF fixture could not be generated")};pdf.insert(page,at:pdf.pageCount)}
            let path=directory.appendingPathComponent("Örnek belge \(number).pdf");guard pdf.write(to:path)else{throw UIAuditError("PDF fixture could not be saved")};fixtures["pdf\(number)"]=path
        }
        let protected=directory.appendingPathComponent("Protected.pdf")
        guard let document=PDFDocument(url:fixtures["pdf1"]!),document.write(to:protected,withOptions:[.ownerPasswordOption:"fixture-owner",.userPasswordOption:"fixture-password"]) else { throw UIAuditError("Protected PDF fixture could not be saved") }
        fixtures["protected"]=protected
        let video=directory.appendingPathComponent("Holiday clip.mp4")
        let sound=directory.appendingPathComponent("Interview.mp3")
        if (try? ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","sine=frequency=330:duration=8","-ac","2",sound.path])) != nil { fixtures["audio"]=sound }
        if (try? ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","testsrc2=size=1280x720:rate=30:duration=6","-f","lavfi","-i","sine=frequency=440:duration=6","-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac","-shortest",video.path])) != nil { fixtures["video"]=video }
        fixtures["image"]=imageURL;fixtures["text"]=textURL;fixtures["missing"]=directory.appendingPathComponent("Missing original.png")
    }
    private func run()async throws {
        try prepareOutput()
        validatorChecks=try UIAuditChecks.run()
        validatorChecks += try UIAuditChecks.redactionPreviews(at:options.output.appendingPathComponent("redaction-preview"))
        let originalArguments=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
        self.originalArguments=originalArguments
        try makeFixtures()
        for language in options.languages {for appearance in options.appearances {for scene in options.scenes {
            // Release the previous SwiftUI graph before changing the process-only
            // overrides. Every cell gets a new AppStorage identity and domain.
            window?.contentView=nil;window?.close();window=nil
            let suite="Nar.UIAudit."+UUID().uuidString;suites.insert(suite)
            guard let defaults=UserDefaults(suiteName:suite) else{throw UIAuditError("Isolated audit preferences could not be created")}
            var arguments=originalArguments;arguments["appLanguage"]=language;arguments["appAppearance"]=appearance;arguments["reduceAnimations"]=true;arguments["soundsAndHapticsEnabled"]=false;arguments["wheelSound"]=false;arguments["wheelHaptics"]=false;arguments["sound"]=false;arguments["reveal"]=false;arguments[NarAccent.key]=NarAccent.presets[0].hex
            UserDefaults.standard.setVolatileDomain(arguments,forName:UserDefaults.argumentDomain)
            // Each UserDefaults instance caches its own volatile search domains.
            // Set both stores so NSArgumentDomain cannot mask this cell's suite.
            defaults.setVolatileDomain(arguments,forName:UserDefaults.argumentDomain)
            defaults.set(language,forKey:"appLanguage");defaults.set(appearance,forKey:"appAppearance");defaults.set(true,forKey:"reduceAnimations")
            NSApp.appearance=NSAppearance(named:appearance=="dark" ? .darkAqua:.aqua)
            observedPreferences=[:]
            do {try await capture(scene:scene,appearance:appearance,language:language,defaults:defaults)}
            catch{records.append(["scene":scene,"appearance":appearance,"language":language,"status":"failed","issues":[error.localizedDescription]])}
        }}}
    }
    private func capture(scene:String,appearance:String,language:String,defaults:UserDefaults)async throws {
        window?.close();window=nil
        let state=AppState(),recorder=UIAuditLayout()
        let image=fixtures["image"]!
        if scene.hasPrefix("editor."){state.inputs=[image]}
        let isEditor=scene.hasPrefix("editor.")
        let view:AnyView,size:NSSize
        switch scene {
        case "pdf.password":
            let model=PDFUnlockModel();_ = try? model.open(fixtures["protected"]!)
            view=AnyView(PDFUnlockView(model:model,busy:false,onUnlock:{}).padding(24).frame(maxWidth:.infinity,maxHeight:.infinity).background(NarPalette.canvas).tint(.nar).buttonStyle(NarButtonStyle(.secondary,compact:true)));size=NSSize(width:480,height:220)
        case "chat.setup":view=AnyView(ChatAboutView(model:ChatAboutModel(inputs:[image],state:state,openSettings:{})));size=NSSize(width:620,height:720)
        case "chat.conversation":
            let model=ChatAboutModel(inputs:[image],state:state,openSettings:{});model.loadSample(attachment:fixtures["text"]!)
            // Paste checks on a private clipboard: a picture is added, text is left to the message field, a copied file is added.
            let board=NSPasteboard(name:NSPasteboard.Name("NarAuditPaste"))
            board.clearContents();board.setData(try? Data(contentsOf:image),forType:.png)
            let picture=model.paste(from:board)
            board.clearContents();board.setString("Some copied words",forType:.string)
            let words=model.paste(from:board)
            board.clearContents();board.writeObjects([(fixtures["audio"] ?? fixtures["text"]!) as NSURL])
            let file=model.paste(from:board)
            board.releaseGlobally()
            print("CHAT_PASTE picture=\(picture) text=\(words) file=\(file) pending=\(model.pending.map(\.lastPathComponent))")
            view=AnyView(ChatAboutView(model:model));size=NSSize(width:620,height:1000)
        case "setup.tools":view=AnyView(ToolSetupView(model:ToolSetupModel()));size=NSSize(width:600,height:720)
        case "download":view=AnyView(WebDownloadView(model:WebDownloadModel(state:state),state:state));size=NSSize(width:660,height:640)
        case "jobs.queue":
            let preferences = FormatPreferences(defaults: defaults)
            var choice = preferences.general
            choice.videoMaxHeight = 720
            preferences.saveGeneral(choice)
            preferences.savePreset("Travel")
            preferences.saveGeneral(.init())
            preferences.formatPresets["mp4"] = "Travel"
            guard preferences.options(for: "MP4").videoMaxHeight == 720,
                  preferences.options(for: "mov").videoMaxHeight == 0 else {
                throw UIAuditError("Preset affected the wrong format")
            }
            preferences.applyPreset("Travel")
            preferences.removePreset("Travel")
            guard preferences.formatPresets.isEmpty else { throw UIAuditError("Deleted preset still active") }
            guard preferences.general == choice else { throw UIAuditError("Preset round trip failed") }
            try await checkActivity(image: image)
            state.settingsSection = .general
            state.beginJob("Converting photos")
            state.progress = 0.6
            state.progressIsDeterminate = true
            state.execute(.convert("jpg"), inputs: [image])
            state.execute(.convert("png"), inputs: [image])
            state.remember(JobRecord(title: "Convert to JPG · Photo.png", detail: "1 of 1 finished", files: [image]))
            view = AnyView(SettingsRoot(state: state))
            size = NSSize(width: 680, height: 560)
        case "settings.general","settings.wheel","settings.formats","settings.ai","settings.about":
            state.settingsSection=scene=="settings.formats" ? .formats:scene=="settings.wheel" ? .wheel:scene=="settings.ai" ? .ai:scene=="settings.about" ? .about:.general
            view=AnyView(SettingsRoot(state:state));size=NSSize(width:700,height:590)
        case "editor.crop-image","editor.annotate-image","editor.frame-image":
            let tool:ToolKind=scene=="editor.crop-image" ? .cropImage:scene=="editor.annotate-image" ? .annotateImage:.frameImage
            view=AnyView(ToolEditor(state:state,tool:tool));size=NSSize(width:900,height:420)
        case "editor.collage":
            state.inputs=[image,fixtures["text-image"] ?? image,image]
            view=AnyView(ToolEditor(state:state,tool:.createCollage));size=NSSize(width:1000,height:720)
        case "editor.edit-image","editor.redact-image","editor.compress-image","editor.metadata-image":
            let tool:ToolKind=["editor.edit-image":.editImage,"editor.redact-image":.redactImage,"editor.compress-image":.compress,"editor.metadata-image":.removeMetadata][scene]!
            if tool == .redactImage,let receipt=fixtures["text-image"] { state.inputs=[receipt] }
            view=AnyView(ToolEditor(state:state,tool:tool));size=NSSize(width:1000,height:720)
        case let name where name.hasPrefix("editor.video-"):
            guard let video=fixtures["video"],let tool=ToolKind(rawValue:String(name.dropFirst("editor.video-".count))) else { throw UIAuditError("The video fixture needs ffmpeg") }
            state.inputs=[video]
            view=AnyView(ToolEditor(state:state,tool:tool));size=NSSize(width:1000,height:760)
        case "editor.audio":
            guard let sound=fixtures["audio"] else { throw UIAuditError("The audio fixture needs ffmpeg") }
            state.inputs=[sound]
            view=AnyView(ToolEditor(state:state,tool:.editAudio));size=NSSize(width:1000,height:700)
        case "reader.text":
            view=AnyView(TextReaderView(inputs:[fixtures["text-image"] ?? image],onSuccess:{ _ in }));size=NSSize(width:980,height:660)
        case let name where name.hasPrefix("text."):
            let part=String(name.dropFirst("text.".count))
            let samples:[String:(String,String)]=[
                "translate":("Could you send me the report before the meeting tomorrow?\n\nI would like to read it on the train.","Yarınki toplantıdan önce raporu bana gönderebilir misin?\n\nTrende okumak istiyorum."),
                "simplify":("The app is notarized and its signature is valid.","Apple checked the app (this is called notarized), and its signature (proof of who made it) is good.\n\nIt is like a sealed letter: the seal shows who sent it, and that nobody opened it.\n\n- Notarized: checked by Apple.\n- Signature: proof of who made the app."),
                "correct":("She dont has the report yet, but she said she will send it tomorow morning.\n\nPlease let me know if you needs anything else","She doesn't have the report yet, but she said she will send it tomorrow morning.\n\nPlease let me know if you need anything else."),
                "correct-clean":("The report is ready.","The report is ready."),
                "correct-style":("I hope this email finds you well. It's not just a delay, it's a crucial turning point for our project.","The project is late, and we need to talk about it."),
                "summarize":("The team met on Monday to discuss the spring release and the open work.","The team will release the new version on 14 March, two weeks later than planned.\n\n- Testing starts on 1 March.\n- Maps and search still need work.\n- The budget stays at 12,000 euros."),
                "error":("The report is ready.","")]
            guard let sample=samples[part] else { throw UIAuditError("Unknown audit scene") }
            let model=TextActionModel(text:sample.0,action:part.hasPrefix("correct") ? .correct:TextAction(rawValue:part) ?? .summarize)
            if part=="translate" { model.language="Turkish" }
            if part=="correct-style" { model.style = .humanize }
            if part=="simplify" { model.extras=[.analogy,.keyWords] }
            if sample.1.isEmpty { model.error="The AI service did not answer. Check your connection." } else { model.finish(sample.1) }
            view=AnyView(TextActionView(model:model));size=TextActionWindow.size(for:model.action,text:sample.0)
        case "folder.metadata":
            view=AnyView(FolderInfoView(urls:[image.deletingLastPathComponent()]));size=NSSize(width:480,height:640)
        case "wheel.convert","wheel.change","wheel.send","wheel.info","wheel.folder":
            let wheel=WheelView(frame:NSRect(x:0,y:0,width:WheelGeometry.layeredSize,height:WheelGeometry.layeredSize));wheel.inputs=[image]
            wheel.setMenus(WheelMenus.menus(for:[scene == "wheel.folder" ? image.deletingLastPathComponent():image]),open:scene == "wheel.folder" ? .convert:WheelGroup(rawValue:String(scene.dropFirst("wheel.".count))))
            wheel.selected=0
            let host=NSWindow(contentRect:NSRect(x:0,y:0,width:WheelGeometry.layeredSize,height:WheelGeometry.layeredSize),styleMask:[.titled,.closable],backing:.buffered,defer:false);host.isReleasedWhenClosed=false;host.title="Nar UI Audit · "+scene;host.contentView=wheel;host.center();host.makeKeyAndOrderFront(nil);window=host;NSApp.activate(ignoringOtherApps:true)
            wheel.updateAccessibility()
            try await settle(recorder:nil)
            try save(scene:scene,appearance:appearance,language:language,view:wheel,recorder:nil,issues:wheel.labelAuditIssues())
            return
        case "wheel.pdf-multiple","wheel.windows","wheel.text","wheel.web":
            let ring:[WheelItem]=scene=="wheel.windows" ? WindowPlacement.wheel.map { WheelItem(title:$0.title,symbol:"rectangle",windowPlacement:$0) }
                :scene=="wheel.text" ? TextAction.allCases.map { WheelItem(title:$0.title,symbol:$0.symbol,textAction:$0) }
                :scene=="wheel.web" ? WheelMenus.web([URL(string:"https://www.youtube.com/watch?v=dQw4w9WgXcQ")!]):[]
            let side=ring.isEmpty ? WheelGeometry.layeredSize:WheelGeometry.singleSize(ring.count)
            let wheel=WheelView(frame:NSRect(x:0,y:0,width:side,height:side));let inputs=[fixtures["pdf1"]!,fixtures["pdf2"]!]
            wheel.inputs=inputs
            if !ring.isEmpty { wheel.setItems(ring);wheel.selected=0 }
            else { wheel.setMenus(WheelMenus.menus(for:inputs),open:.change) }
            let host=NSWindow(contentRect:NSRect(x:0,y:0,width:side,height:side),styleMask:[.titled,.closable],backing:.buffered,defer:false);host.isReleasedWhenClosed=false;host.title="Nar UI Audit · "+scene;host.contentView=wheel;host.center();host.makeKeyAndOrderFront(nil);window=host;NSApp.activate(ignoringOtherApps:true)
            wheel.updateAccessibility()
            try await settle(recorder:nil)
            observedPreferences=try await verifyPreferences(scene:scene,appearance:appearance,language:language,defaults:defaults,view:wheel)
            try save(scene:scene,appearance:appearance,language:language,view:wheel,recorder:nil,issues:wheel.labelAuditIssues())
            return
        default:throw UIAuditError("Unknown audit scene")
        }
        let root=view.narLanguage().defaultAppStorage(defaults).uiAuditRoot(recorder)
        let host:NSWindow
        if isEditor {host=ToolPanel(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless,.closable],backing:.buffered,defer:false)}
        else {host=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable],backing:.buffered,defer:false)}
        host.isReleasedWhenClosed=false;host.title="Nar UI Audit · "+scene;host.contentView=NSHostingView(rootView:root);host.center();window=host;host.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        // Read Text reads on open; give Vision a moment so the proof shows the result.
        if scene == "editor.collage" { try await Task.sleep(nanoseconds:4_000_000_000) }
        if scene == "reader.text" {
            let deadline = Date().addingTimeInterval(150)
            while recorder.status != "ready" && Date() < deadline {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard recorder.status == "ready", recorder.frames["reader.words"] != nil,
                  recorder.frames["reader.findings"] != nil else { throw UIAuditError("Reader did not return results") }
        }
        try await settle(recorder:isEditor ? recorder:nil)
        guard let content=host.contentView else{throw UIAuditError("Scene has no content view")}
        observedPreferences=try await verifyPreferences(scene:scene,appearance:appearance,language:language,defaults:defaults,view:content)
        // Metadata has no preview pane, so it has no preview probe.
        let issues=recorder.issues(in:content.bounds,editor:isEditor && scene != "editor.metadata-image")
        try save(scene:scene,appearance:appearance,language:language,view:content,recorder:recorder,issues:issues)
    }
    /// Runs on the audit fixtures only. Keep the source and verify recovery after a failed job.
    private func checkActivity(image: URL) async throws {
        let state = AppState()
        var surfaced = false
        state.onJobError = { surfaced = true }
        let missing = image.deletingLastPathComponent().appendingPathComponent("missing.png")
        state.execute(.convert("jpg"), inputs: [missing])
        state.execute(.convert("jpg"), inputs: [image])
        let deadline = Date().addingTimeInterval(10)
        while state.working && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        guard surfaced, state.error != nil, state.waiting.count == 1,
              let failed = state.activity.first, failed.retry?.inputs == [missing]
        else { throw UIAuditError("A failed conversion did not offer recovery") }
        try FileManager.default.copyItem(at: image, to: missing)
        defer { try? FileManager.default.removeItem(at: missing) }
        state.retryJob(failed.id)
        while (state.working || !state.waiting.isEmpty) && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard state.error == nil, state.activity.count == 3,
              state.activity[0].title.contains(missing.lastPathComponent),
              state.activity[1].title.contains(image.lastPathComponent),
              state.activity.prefix(2).allSatisfy({ !$0.files.isEmpty && $0.retry == nil })
        else { throw UIAuditError("Retry or queue order failed") }
    }

    private func settle(recorder:UIAuditLayout?)async throws {
        let deadline=Date().addingTimeInterval(12);var previous:[String:CGRect]=[:],stable=0
        while Date()<deadline {
            window?.contentView?.layoutSubtreeIfNeeded();window?.displayIfNeeded()
            let artworkReady=await FileArtworkCache.shared.pendingCount==0
            if let recorder {
                if recorder.status.hasPrefix("failed:"){throw UIAuditError(recorder.status)}
                if artworkReady,recorder.status=="ready",!recorder.frames.isEmpty,recorder.frames==previous {stable+=1}else{stable=0}
                previous=recorder.frames
            }else if artworkReady{stable+=1}else{stable=0}
            if stable>=3 {return}
            try await Task.sleep(nanoseconds:40_000_000)
        }
        throw UIAuditError("Scene readiness/layout did not settle before the audit deadline")
    }
    private func ownAccessibilityElements(_ view:NSView)->[NSAccessibilityProtocol] {
        var queue:[Any]=[view],elements:[NSAccessibilityProtocol]=[],visited=Set<ObjectIdentifier>()
        while !queue.isEmpty,elements.count<2000 {
            let item=queue.removeFirst()
            guard let element=item as? NSAccessibilityProtocol else{continue}
            let identity=ObjectIdentifier(element as AnyObject)
            guard visited.insert(identity).inserted else{continue}
            elements.append(element);queue.append(contentsOf:element.accessibilityChildren() ?? [])
        }
        return elements
    }
    private func nativeViews(_ view:NSView)->[NSView] {[view]+view.subviews.flatMap{nativeViews($0)}}
    private func renderedSelections(_ view:NSView)->[String:String] {
        let elements=ownAccessibilityElements(view),views=nativeViews(view)
        var values:[String:String]=[:]
        if let language=elements.first(where:{$0.accessibilityIdentifier()=="AppLanguage"}) {
            if let value=language.accessibilityValue() as? String {values["languagePicker"]=value}
            else if let title=language.accessibilityTitle(){values["languagePicker"]=title}
        }
        if let control=views.compactMap({$0 as? NSPopUpButton}).first(where:{["English"].contains($0.titleOfSelectedItem ?? "")}),let selected=control.titleOfSelectedItem {
            values["languagePicker"]=selected
        }
        if values["languagePicker"]==nil {
            let diagnostic=elements.filter{$0.accessibilityIdentifier()=="AppLanguage" || $0.accessibilityRole() == .popUpButton}.prefix(12).map { element in
                "id=\(element.accessibilityIdentifier() ?? "nil") role=\(element.accessibilityRole()?.rawValue ?? "nil") title=\(element.accessibilityTitle() ?? "nil") label=\(element.accessibilityLabel() ?? "nil") value=\(String(describing:element.accessibilityValue()))"
            }
            let native=views.compactMap{$0 as? NSPopUpButton}.map{"native=\(type(of:$0)) title=\($0.titleOfSelectedItem ?? "nil")"}
            values["languagePickerDiagnostics"]=(diagnostic+native).joined(separator:"; ")
        }
        // AppKit-backed and SwiftUI accessibility-backed segmented pickers are
        // both queried in-process. No AXUIElement/TCC or input injection is used.
        let expected=[L10n.text("System"),L10n.text("Light"),L10n.text("Dark")]
        if let control=views.compactMap({$0 as? NSSegmentedControl}).first(where:{candidate in
            candidate.segmentCount==3 && (0..<3).map{candidate.label(forSegment:$0) ?? ""}==expected
        }),control.selectedSegment>=0 {values["appearancePicker"]=["system","light","dark"][control.selectedSegment]}
        if values["appearancePicker"]==nil {
            for element in elements {
                let children=(element.accessibilityChildren() ?? []).compactMap{$0 as? NSAccessibilityProtocol}
                let choices=children.filter{child in expected.contains(child.accessibilityLabel() ?? child.accessibilityTitle() ?? "")}
                guard choices.count==3 else{continue}
                if let selected=choices.first(where:{($0.accessibilityValue() as? NSNumber)?.intValue==1}),let index=expected.firstIndex(of:selected.accessibilityLabel() ?? selected.accessibilityTitle() ?? "") {
                    values["appearancePicker"]=["system","light","dark"][index];break
                }
            }
        }
        return values
    }
    private func verifyPreferences(scene:String,appearance:String,language:String,defaults:UserDefaults,view:NSView)async throws->[String:String] {
        let deadline=Date().addingTimeInterval(3)
        var values:[String:String]=[:],issues:[String]=[]
        repeat {
            values=["suiteAppearance":defaults.string(forKey:"appAppearance") ?? "missing","suiteLanguage":defaults.string(forKey:"appLanguage") ?? "missing","standardAppearance":UserDefaults.standard.string(forKey:"appAppearance") ?? "missing","standardLanguage":L10n.language,"effectiveAppearance":view.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? "dark":"light"]
            issues=[]
            for key in ["suiteAppearance","standardAppearance","effectiveAppearance"] where values[key] != appearance {issues.append(key+"="+(values[key] ?? "missing"))}
            for key in ["suiteLanguage","standardLanguage"] where values[key] != language {issues.append(key+"="+(values[key] ?? "missing"))}
            if scene=="settings.general" {
                values.merge(renderedSelections(view),uniquingKeysWith:{$1})
                if values["appearancePicker"] != appearance {issues.append("rendered appearance picker="+(values["appearancePicker"] ?? "unavailable"))}
            }
            if issues.isEmpty {return values}
            try await Task.sleep(nanoseconds:40_000_000)
            view.layoutSubtreeIfNeeded()
        }while Date()<deadline
        throw UIAuditError("Requested \(appearance)/\(language) preferences did not reach the rendered scene: "+issues.joined(separator:", "))
    }
    private func save(scene:String,appearance:String,language:String,view:NSView,recorder:UIAuditLayout?,issues:[String])throws {
        guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw UIAuditError("Own-view renderer could not allocate a bitmap")}
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let raster=UIAuditRaster.inspect(bitmap)
        var captureIssues=issues
        if !raster.nonBlank {captureIssues.append("The own-view render is blank or contains insufficient visible scene content.")}
        guard let data=bitmap.representation(using:.png,properties:[:]) else{throw UIAuditError("Own-view renderer did not return PNG data")}
        let file=scene+"-"+appearance+"-"+language+".png";try data.write(to:options.output.appendingPathComponent(file),options:.atomic)
        records.append(["scene":scene,"appearance":appearance,"language":language,"image":file,"status":captureIssues.isEmpty ? "captured":"failed","issues":captureIssues,"frames":recorder?.jsonFrames ?? [:],"width":view.bounds.width,"height":view.bounds.height,"renderedSamples":raster.samples,"visibleSamples":raster.visibleSamples,"sampledColors":raster.colors,"observedPreferences":observedPreferences])
    }
    private func writeManifest()throws {
        guard outputPrepared else{throw UIAuditError("Output destination did not pass audit preflight")}
        let report:[String:Any]=["schemaVersion":1,"platform":"macOS","passed":successful,"renderTechnique":"own-view-cacheDisplay","validatorChecks":validatorChecks,"limitations":["Render proofs do not include live window-server glass or native titlebar chrome; verify those through Computer Use.","Relative history date labels use the run date."],"captures":records]
        try FileManager.default.createDirectory(at:options.output,withIntermediateDirectories:true)
        let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]);try data.write(to:options.output.appendingPathComponent("manifest.json"),options:.atomic)
    }
}
