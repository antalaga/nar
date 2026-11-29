import AppKit
import SwiftUI
import NarCore
import UniformTypeIdentifiers
import ServiceManagement
import NarUpdates
import ApplicationServices

struct SettingsView:View {
    @ObservedObject var updater:AppUpdater
    @Binding var section:SettingsSection
    @State private var selectedFormat="jpg"
    @State private var formatSearch=""
    @ObservedObject private var preferences=FormatPreferences.shared
    @AppStorage("enabled") private var enabled=true
    @AppStorage("reveal") private var reveal=true
    @AppStorage("wheelScale") private var wheelScale=1.0
    @AppStorage("conversionFanTheme") private var fanTheme="glass"
    @AppStorage(NarAccent.key) private var accent=NarAccent.presets[0].hex
    @State private var customAccent=Color(nsColor:NarAccent.color)
    @State private var accentWrite:Task<Void,Never>?
    @AppStorage("soundsAndHapticsEnabled") private var feedback=true
    @AppStorage("floatWheelBehavior") private var floatBehavior="createNew"
    @AppStorage(DefaultApps.terminalKey) private var terminalApplication="com.apple.Terminal"
    @AppStorage(DefaultApps.mapsKey) private var mapsApplication="apple"
    @State private var wheelOrder=WheelMenus.order
    @State private var shortcutsRevision=0
    @State private var launch=false
    @State private var launchNeedsApproval=false
    @State private var launchError:String?
    @AppStorage("appAppearance") private var appAppearance="system"
    @AppStorage("appLanguage") private var appLanguage="en"
    @AppStorage("windowManagementEnabled") private var windowManagementEnabled=true
    @State private var windowAccessibility=AXIsProcessTrusted()
    @State private var toolsReady=ExternalToolSetup.status.ready
    init(updater:AppUpdater,section:Binding<SettingsSection>) {
        self.updater=updater
        _section=section
    }
    var body:some View {
        VStack(spacing:0) {
            tabs
            Group {
                switch section {
                case .general:general
                case .shortcuts:shortcuts
                case .formats:formats
                case .folders:FolderSettingsView()
                case .about:about
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity).id(section).transition(.opacity)
        }.id(accent).background(NarPalette.canvas).tint(.nar)
        .buttonStyle(NarButtonStyle()).toggleStyle(.switch).groupBoxStyle(NarGroupBoxStyle()).narAnimation(value:section)
        .onAppear { readLaunchStatus();if terminalApplication == "com.termius-dmg.mac" { terminalApplication="com.apple.Terminal" } }
        .onReceive(NotificationCenter.default.publisher(for:.toolSetupChanged)) { _ in toolsReady=ExternalToolSetup.status.ready }
        .onChange(of:feedback) { UserDefaults.standard.set($0,forKey:"sound") }
        .onChange(of:appAppearance) { NarAppearance.apply($0) }
    }
    /// Settings is one screen of the main window; its parts are tabs, not a second sidebar.
    private var tabs:some View {
        HStack(spacing:4) {
            Spacer()
            ForEach(SettingsSection.allCases) { item in
                Button { section=item } label:{ LText(item.rawValue).lineLimit(1).fixedSize() }
                    .buttonStyle(NarButtonStyle(section==item ? .secondary:.quiet,compact:true)).accessibilityAddTraits(section==item ? .isSelected:[])
            }
            Spacer()
        }.padding(.horizontal,26).padding(.top,14).padding(.bottom,10)
    }
    private var general:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"General").padding(.bottom,4)
            GroupBox("Appearance") {
                VStack(spacing:16) {
                    HStack { Text("Theme");Spacer();Picker("Theme",selection:$appAppearance) { Text("System").tag("system");Text("Light").tag("light");Text("Dark").tag("dark") }.labelsHidden().pickerStyle(.segmented).frame(width:230) }
                    HStack {
                        VStack(alignment:.leading,spacing:3) { LText("Color");LText("Used for the app and the wheel.").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        HStack(spacing:2) {
                            ForEach(NarAccent.presets,id:\.hex) { preset in
                                Swatch(label:preset.name,selected:accent.uppercased() == preset.hex,action:{ accent=preset.hex;customAccent=Color(nsColor:NarAccent.color) }) { Color(cgColor:NarAccent.parse(preset.hex)) }
                            }
                            ColorPicker("Custom color",selection:$customAccent,supportsOpacity:false).labelsHidden().padding(.leading,4).help(L10n.text("Choose any color"))
                                .onChange(of:customAccent) { color in
                                    // Apply after a short pause, so dragging in the color panel stays smooth.
                                    accentWrite?.cancel()
                                    accentWrite=Task { @MainActor in
                                        try? await Task.sleep(nanoseconds:500_000_000)
                                        guard !Task.isCancelled else { return }
                                        let hex=ImageColorCodec.backgroundHex(NSColor(color)).prefix(7).uppercased()
                                        if hex != accent.uppercased() { accent=String(hex) }
                                    }
                                }
                        }
                    }
                }.padding(10)
            }
            GroupBox("Behavior") {
                VStack(alignment:.leading,spacing:14) {
                    switchRow("Launch at login",Binding(get:{launch},set:updateLaunch))
                    if launchNeedsApproval { HStack { Text("Allow Nar in macOS Login Items.").font(.caption).foregroundStyle(.secondary);Spacer();Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() } } }
                    if let launchError { Text(launchError).font(.caption).foregroundStyle(.secondary) }
                    switchRow("Show finished files in Finder",$reveal)
                    HStack(spacing:12) {
                        LText("Sound and haptic feedback")
                        Spacer()
                        Button("Try it") { _ = WheelFeedback.shared.testPreview() }.disabled(!feedback)
                        Toggle("Sound and haptic feedback",isOn:$feedback).labelsHidden()
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Default apps") {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        Text("Terminal");Spacer()
                        Picker("Terminal",selection:Binding(get:{terminalApplication},set:{ value in
                            if value == "choose" { if let id=DefaultApps.chooseApp() { terminalApplication=id } } else { terminalApplication=value }
                        })) {
                            ForEach(DefaultApps.installedTerminals,id:\.id) { app in Text(verbatim:app.name).tag(app.id) }
                            Divider()
                            Text("Other app…").tag("choose")
                        }.labelsHidden().frame(maxWidth:240)
                    }
                    if let app=DefaultApps.url(terminalApplication),!DefaultApps.opensFolders(terminalApplication,at:app) {
                        LText("\(DefaultApps.name(terminalApplication)) always starts in your home folder. Nar opens it and copies a cd command: paste it to go to the folder.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    HStack {
                        Text("Maps");Spacer()
                        Picker("Maps",selection:$mapsApplication) { ForEach(DefaultApps.Maps.allCases,id:\.rawValue) { LText($0.title).tag($0.rawValue) } }.labelsHidden().frame(maxWidth:240)
                    }
                    LText("Terminal opens the folder of the files you drag. Maps shows where a photo was taken.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Nar") {
                HStack(spacing:12) {
                    Text("Nar runs in the background, so the wheel is ready in Finder. Open Nar again to see this window.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button("Quit Nar") { NSApp.terminate(nil) }
                }.padding(10)
            }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }
    /// Everything Nar does outside its window: the drag wheel and window arranging.
    private var shortcuts:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"Shortcuts",subtitle:"Use Nar from Finder and any app, without opening this window.").padding(.bottom,4)
            GroupBox {
                VStack(alignment:.leading,spacing:8) {
                    switchRow("Use shortcuts",$enabled)
                    LText("Turn this off to pause the drag wheel and window arranging.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Drag wheel") {
                VStack(alignment:.leading,spacing:14) {
                    LText("While you drag files in Finder, hold a key or scroll. A wheel opens with the choices. Each scroll step shows the next menu.").font(.caption).foregroundStyle(.secondary)
                    ForEach(WheelShortcut.allCases) { wheel in HStack {
                        LText(wheel.title);Spacer()
                        Picker(LocalizedStringKey(wheel.title),selection:shortcut(wheel)) { ForEach(ModifierPreferences.available(for:wheel)) { chord in Text("\(chord.symbols)  \(chord.title)").tag(chord.rawValue) } }.labelsHidden().frame(maxWidth:240)
                    } }
                    Divider()
                    VStack(alignment:.leading,spacing:8) {
                        LText("Scroll order")
                        ForEach(Array(wheelOrder.enumerated()),id:\.element) { index,mode in
                            HStack(spacing:10) {
                                Text(verbatim:"\(index+1)").font(.system(size:12,weight:.semibold).monospacedDigit()).foregroundStyle(.secondary).frame(width:16)
                                LText(WheelMenus.title(mode));Spacer()
                                Button { moveWheel(index,by:-1) } label:{ Image(systemName:"chevron.up") }.disabled(index == 0).help(L10n.text("Move up")).accessibilityLabel(L10n.text("Move \(WheelMenus.title(mode)) up"))
                                Button { moveWheel(index,by:1) } label:{ Image(systemName:"chevron.down") }.disabled(index == wheelOrder.count-1).help(L10n.text("Move down")).accessibilityLabel(L10n.text("Move \(WheelMenus.title(mode)) down"))
                            }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                        }
                        LText("Scroll up or down while you drag: the first step opens menu 1. Keep scrolling the same way for the next menu.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Divider()
                    HStack { Text("Wheel style");Spacer();Picker("Wheel style",selection:$fanTheme) { Text("Glass").tag("glass");Text("Solid").tag("metallic") }.labelsHidden().pickerStyle(.segmented).frame(width:230) }
                    HStack { Text("Wheel size");Spacer();Slider(value:$wheelScale,in:0.85...1.4).frame(width:180);Text(Int(wheelScale*100),format:.percent).monospacedDigit().frame(width:44,alignment:.trailing) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }.id(shortcutsRevision)
            GroupBox("File actions") {
                VStack(alignment:.leading,spacing:16) {
                    HStack { Text("Float behavior");Spacer();Picker("Float behavior",selection:$floatBehavior) { Text("Create a New Float").tag("createNew");Text("Add Files to an Existing Float").tag("addToExisting") }.labelsHidden().frame(maxWidth:240) }
                }.padding(10)
            }
            GroupBox("Window arranging") {
                VStack(alignment:.leading,spacing:13) {
                    switchRow("Arrange windows while dragging",$windowManagementEnabled)
                    Text("Hold ⇧ or ⌘ while you drag a window by its title bar. Release over a layout to place the window. Esc cancels.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !windowAccessibility {
                        HStack {
                            Text("Allow \(WindowManagementController.permissionName) once to move and resize other apps’ windows.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open permission settings…") { WindowManagementController.requestAccess() }
                        }
                    } else { Label("\(WindowManagementController.permissionName) is enabled",systemImage:"checkmark.circle").font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            .onReceive(Timer.publish(every:2,on:.main,in:.common).autoconnect()) { _ in windowAccessibility=AXIsProcessTrusted() }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }
    private var about:some View {
        ScrollView { VStack(spacing:22) {
            AboutSettingsView()
            if Bundle.main.object(forInfoDictionaryKey:"NarExternalTools") as? Bool == true {
                GroupBox("Tools") {
                    HStack {
                        Text(toolsReady ? "Media and Office tools are ready.":"Media and Office tools are not installed.").font(.callout)
                        Spacer()
                        Button("Set up tools…") { NotificationCenter.default.post(name:.showToolSetup,object:nil) }
                    }.padding(10)
                }
            }
            Button("Show the welcome tour") { NotificationCenter.default.post(name:.showWelcome,object:nil) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }
    /// Defaults for each file type Nar saves: the quality and options it uses every time you convert to it.
    private var formats:some View {
        VStack(alignment:.leading,spacing:0) {
            NarPageHeading(title:"Formats",subtitle:"Choose how Nar saves each file type when it converts. Pick a format on the left, then set its quality and options. Every later conversion to that format uses them.")
                .padding(.horizontal,26).padding(.top,6).padding(.bottom,16)
            HStack(spacing:0) {
                VStack(spacing:0) {
                    TextField("Search formats",text:$formatSearch).textFieldStyle(.roundedBorder).padding(12)
                    ScrollView {
                        VStack(alignment:.leading,spacing:2) {
                            ForEach(FormatPreferenceItem.groups,id:\.0) { group in
                                let entries=FormatPreferenceItem.all.filter{$0.group==group.0 && (formatSearch.isEmpty || $0.title.localizedCaseInsensitiveContains(formatSearch) || $0.id.localizedCaseInsensitiveContains(formatSearch))}
                                if !entries.isEmpty {
                                    Text(verbatim:L10n.uppercase(group.0)).font(.system(size:10,weight:.bold,design:.rounded)).tracking(0.9).foregroundStyle(.secondary).padding(.horizontal,10).padding(.top,12).padding(.bottom,4)
                                    ForEach(entries) { item in formatRow(item) }
                                }
                            }
                        }.padding(.horizontal,8).padding(.bottom,12)
                    }
                }.frame(width:170)
                Divider()
                FormatSettingsDetail(format:FormatPreferenceItem.all.first{$0.id==selectedFormat} ?? FormatPreferenceItem.all[0],preferences:preferences).frame(maxWidth:.infinity,maxHeight:.infinity)
            }.frame(maxHeight:.infinity).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
                .padding(.horizontal,26).padding(.bottom,22)
        }.frame(maxHeight:.infinity,alignment:.top)
    }
    private func formatRow(_ item:FormatPreferenceItem)->some View {
        let selected=item.id == selectedFormat
        return Button { selectedFormat=item.id } label:{
            HStack {
                Text(verbatim:item.id=="gz" ? "GZIP":item.id.uppercased()).font(.system(size:12,weight:selected ? .semibold:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                if item.isInputOnly { LText("Opens only").font(.system(size:9)).foregroundStyle(.secondary) }
            }.padding(.horizontal,10).padding(.vertical,6)
                .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                .background(selected ? Color.nar.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                .contentShape(RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    private func moveWheel(_ index:Int,by step:Int) {
        let target=index+step
        guard wheelOrder.indices.contains(target) else { return }
        wheelOrder.swapAt(index,target);WheelMenus.order=wheelOrder
    }
    /// Label on the left, switch on the right, so every setting reads the same way.
    private func switchRow(_ title:String,_ isOn:Binding<Bool>)->some View {
        HStack(spacing:12) { LText(title);Spacer();Toggle(LocalizedStringKey(title),isOn:isOn).labelsHidden() }
    }
    private func shortcut(_ wheel:WheelShortcut)->Binding<UInt> {
        Binding(get:{ModifierPreferences.chord(for:wheel).rawValue},set:{if ModifierPreferences.set(.init(rawValue:$0),for:wheel) { shortcutsRevision += 1 }})
    }
    /// An unregistered ad-hoc build reports .notFound although register() works,
    /// so the toggle always stays enabled and a real failure shows its own error.
    private func readLaunchStatus() {
        let status=SMAppService.mainApp.status
        launch=status == .enabled || status == .requiresApproval;launchNeedsApproval=status == .requiresApproval
    }
    private func updateLaunch(_ value:Bool) {
        do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() };launchError=nil } catch { launchError=L10n.text("macOS did not change Login Items: ")+error.localizedDescription }
        readLaunchStatus()
    }
}

enum SettingsSection:String,CaseIterable,Identifiable {
    case general="General",shortcuts="Shortcuts",formats="Formats",folders="Folders",about="About"
    var id:String { rawValue }
    }

private struct FormatSettingsDetail:View {
    let format:FormatPreferenceItem
    @ObservedObject var preferences:FormatPreferences
    private var isVideo:Bool { ["mp4","mov","mkv","webm","avi","wmv"].contains(format.id) }
    private var hasQuality:Bool { ["jpg","webp","heic","avif"].contains(format.id) || isVideo }
    private var hasMetadata:Bool { ["jpg","png","webp","heic","tiff","avif"].contains(format.id) }
    private var hasAudioBitrate:Bool { ["mp3","m4a","ogg","opus","wma"].contains(format.id) }
    private var hasDepth:Bool { ["wav","aiff"].contains(format.id) }
    private var hasCompression:Bool { ["flac","zip","gz"].contains(format.id) }
    private var hasLayout:Bool { ["docx","pages","epub"].contains(format.id) }
    private var hasControls:Bool { hasQuality || hasMetadata || hasAudioBitrate || hasDepth || hasCompression || hasLayout || format.id=="gif" }
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            VStack(alignment:.leading,spacing:6) {
                LText(format.isInputOnly ? format.title:"Saving as \(format.title)").font(.system(size:20,weight:.bold,design:.rounded)).tracking(-0.4)
                LText(format.compatibilityLabel).font(.caption).foregroundStyle(.secondary)
            }
            if format.isInputOnly { Text("Choose an output format in the sidebar to set its defaults.").foregroundStyle(.secondary).padding(.vertical,14) }
            else if hasControls {
                GroupBox { VStack(alignment:.leading,spacing:18) {
                    HStack { Text("Conversion").font(.headline);Spacer();Button("Restore defaults") { preferences.restoreDefaults(for:format.id) }.controlSize(.small) }
                    Divider()
                    if hasQuality { row("Quality") { Picker("Quality",selection:profile(\.quality)) { ForEach(OutputQuality.allCases) { LText($0.title).tag($0) } }.labelsHidden() } }
                    if hasMetadata { Toggle("Preserve metadata",isOn:profile(\.preserveMetadata)) }
                    if hasAudioBitrate { row("Bitrate") { Picker("Audio bitrate",selection:profile(\.audioBitrate)) { ForEach([128,192,256,320],id:\.self) { Text("\($0) kbps").tag($0) } }.labelsHidden() } }
                    if hasDepth { row("Sample depth") { Picker("Sample depth",selection:profile(\.audioSampleDepth)) { Text("Match Source").tag("matchSource");Text("16-bit integer").tag("pcm16");Text("24-bit integer").tag("pcm24");Text("32-bit integer").tag("pcm32");Text("32-bit float").tag("float32") }.labelsHidden() } }
                    if isVideo { row("Maximum height") { Picker("Maximum video height",selection:profile(\.videoMaxHeight)) { Text("Original").tag(0);ForEach([2160,1080,720,480],id:\.self) { Text("\($0)p").tag($0) } }.labelsHidden() } }
                    if hasCompression { row("Compression") { compressionPicker(profile(\.compressionPreset)) } }
                    if format.id=="gif" {
                        row("Frame rate") { Picker("GIF frame rate",selection:profile(\.gifFrameRate)) { ForEach([10,15,24],id:\.self) { Text("\($0) fps").tag($0) } }.labelsHidden() }
                        row("Maximum width") { Picker("GIF maximum width",selection:profile(\.gifMaxWidth)) { ForEach([480,960,1280],id:\.self) { Text("\($0) px").tag($0) } }.labelsHidden() }
                        row("Compression") { compressionPicker(profile(\.compressionPreset)) }
                    }
                    if ["docx","pages"].contains(format.id) { row("PDF layout") { Picker("PDF output layout",selection:profile(\.pdfOfficeLayout)) { Text("Editable paragraphs and tables").tag("editable");Text("Preserve original pages").tag("preservePages") }.labelsHidden() } }
                    if format.id=="epub" { row("PDF layout") { Picker("EPUB layout",selection:profile(\.epubLayout)) { Text("Reflowable text").tag("reflowable");Text("Preserve original pages").tag("fixed") }.labelsHidden() } }
                }.padding(12) }
            } else { Text("This output format has no adjustable conversion defaults.").foregroundStyle(.secondary).padding(.vertical,14) }
            if ["jpg","png"].contains(format.id) { imageCompression }
            if isVideo || format.id=="gif" { videoCompression }
            Spacer(minLength:12)
        }.padding(14) }.id(format.id)
    }
    private var imageCompression:some View {
        GroupBox { VStack(alignment:.leading,spacing:17) {
            HStack { Text("Compression").font(.headline);Spacer();Button("Restore defaults") { preferences.restoreCompressionDefaults(video:false) }.controlSize(.small) }
            Divider()
            row("Image compression") { Picker("Image compression",selection:Binding(get:{CompressionLevel(stored:preferences.imageCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultImageCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
            row("Image size") { Picker("Image size",selection:Binding(get:{preferences.imageCompressionSize},set:{preferences.setCompression($0,key:"defaultImageCompressionSize")})) { Text("Keep original dimensions").tag("original");Text("Large · 2560 px").tag("large");Text("Medium · 1920 px").tag("medium");Text("Small · 1280 px").tag("small") }.labelsHidden() }
        }.padding(12) }
    }
    private var videoCompression:some View {
        GroupBox { VStack(alignment:.leading,spacing:17) {
            HStack { Text("Compression").font(.headline);Spacer();Button("Restore defaults") { preferences.restoreCompressionDefaults(video:true) }.controlSize(.small) }
            Divider()
            row("Video compression") { Picker("Video compression",selection:Binding(get:{CompressionLevel(stored:preferences.videoCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultVideoCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
        }.padding(12) }
    }
    private func profile<T>(_ key:WritableKeyPath<OutputFormatProfile,T>)->Binding<T> {
        Binding(get:{preferences.profile(for:format.id)[keyPath:key]},set:{value in var p=preferences.profile(for:format.id);p[keyPath:key]=value;preferences.save(p,for:format.id)})
    }
    private func row<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View { HStack(alignment:.center,spacing:12) { LText(title);Spacer(minLength:8);content().frame(maxWidth:260) } }
    private func compressionPicker(_ binding:Binding<String>)->some View { Picker("Compression",selection:binding) { Text("Faster").tag("fast");Text("Balanced").tag("balanced");Text("Smallest").tag("maximum") }.labelsHidden() }
}

private struct FolderSettingsView:View {
    @State private var folders:[AllowedFolder]=[]
    @State private var error:String?
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Folders").font(.title2.weight(.semibold))
            Text("Nar saves results beside the originals. Allow a folder once to include every folder inside it.").foregroundStyle(.secondary)
            if folders.isEmpty { VStack(spacing:9) { Image(systemName:"folder.badge.questionmark").font(.system(size:40)).foregroundStyle(.secondary);Text("No folders allowed yet.").foregroundStyle(.secondary) }.frame(maxWidth:.infinity,maxHeight:.infinity) }
            else { List { ForEach(folders) { grant in HStack {
                Image(systemName:"folder").foregroundStyle(Color.nar)
                VStack(alignment:.leading,spacing:3) { Text(URL(fileURLWithPath:grant.path).lastPathComponent);Text(grant.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                Spacer();Button { FolderAccessPreferences.remove(grant);refresh() } label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).help("Remove folder access")
            } } }.listStyle(.inset) }
            if let error { LText(error).font(.caption).foregroundStyle(.red) }
            HStack { Button("Allow Folder…") { choose(home:false) };Button("Allow Home Folder Access…") { choose(home:true) };Spacer() }
        }.padding(24).onAppear(perform:refresh)
    }
    private func refresh() { folders=FolderAccessPreferences.grants() }
    private func choose(home:Bool) {
        let panel=NSOpenPanel();panel.title=L10n.text("Allow Folder Access");panel.prompt=L10n.text("Allow Access");panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.allowsMultipleSelection=true
        panel.message=L10n.text("Choose a folder where Nar may save results. Every folder inside it is included.")
        if home { panel.directoryURL=FileManager.default.homeDirectoryForCurrentUser }
        if panel.runModal() == .OK { do { try FolderAccessPreferences.add(panel.urls);error=nil;refresh() } catch { self.error=error.localizedDescription } }
    }
}

private struct AboutSettingsView:View {
    private var version:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Development" }
    var body:some View {
        VStack(spacing:14) {
            NarMark(size:96,happy:true)
            Text("Nar").font(.system(size:32,weight:.bold,design:.rounded))
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("Convert, edit and download files.\nEverything runs on your Mac.").multilineTextAlignment(.center).foregroundStyle(.secondary)
        }.padding(.top,30).frame(maxWidth:.infinity)
    }
}
