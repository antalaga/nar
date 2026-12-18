import AppKit
import SwiftUI
import NarCore
import UniformTypeIdentifiers
import ServiceManagement
import ApplicationServices

struct SettingsView:View {
    let state:AppState
    @Binding var section:SettingsSection
    @ObservedObject private var toolSetup:ToolSetupModel
    @State private var showsLicenses=false
    @State private var confirmRemove:ToolGroup?
    @ObservedObject private var preferences=FormatPreferences.shared
    @AppStorage("enabled") private var enabled=true
    @AppStorage("reveal") private var reveal=true
    @AppStorage("wheelScale") private var wheelScale=1.0
    @AppStorage("conversionFanTheme") private var fanTheme="glass"
    @AppStorage(UpdateChecker.automaticKey) private var automaticUpdates=true
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon=false
    @AppStorage(NarAccent.key) private var accent=NarAccent.presets[0].hex
    @AppStorage(WheelFeedback.soundKey) private var wheelSound=(UserDefaults.standard.object(forKey:"soundsAndHapticsEnabled") as? Bool) ?? true
    @AppStorage(WheelFeedback.hapticKey) private var wheelHaptics=false
    @AppStorage("floatWheelBehavior") private var floatBehavior="addToExisting"
    @AppStorage(DefaultApps.terminalKey) private var terminalApplication="com.apple.Terminal"
    @AppStorage(DefaultApps.mapsKey) private var mapsApplication="apple"
    @State private var wheelOrder=WheelMenus.order
    @State private var shortcutsRevision=0
    @State private var launch=false
    @State private var launchNeedsApproval=false
    @State private var launchError:String?
    @AppStorage("appAppearance") private var appAppearance="system"
    @AppStorage("windowManagementEnabled") private var windowManagementEnabled=false
    @State private var windowAccessibility=AXIsProcessTrusted()
    init(state:AppState,section:Binding<SettingsSection>) {
        self.state=state
        _toolSetup=ObservedObject(wrappedValue:state.toolSetup)
        _section=section
    }
    var body:some View {
        VStack(spacing:0) {
            tabs
            Group {
                switch section {
                case .general:general
                case .activity:ActivityView(state:state)
                case .wheel:wheel
                case .formats:formats
                case .tools:tools
                case .ai:AIConnectionSettingsView()
                case .text:TextActionSettingsView(section:$section)
                case .about:about
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity).id(section).transition(.opacity)
        }.id(accent).background(NarPalette.canvas).tint(.nar)
        .buttonStyle(NarButtonStyle()).toggleStyle(.switch).groupBoxStyle(NarGroupBoxStyle()).narAnimation(value:section)
        .confirmationDialog(removeTitle,isPresented:Binding(get:{confirmRemove != nil},set:{ if !$0 { confirmRemove=nil } })) {
            Button(L10n.text("Remove"),role:.destructive) {
                if let group=confirmRemove { toolSetup.remove(group) }
                confirmRemove=nil
            }
            Button(L10n.text("Cancel"),role:.cancel) { confirmRemove=nil }
        }
        .onAppear { readLaunchStatus();toolSetup.refresh();if terminalApplication == "com.termius-dmg.mac" { terminalApplication="com.apple.Terminal" } }
        .onReceive(NotificationCenter.default.publisher(for:.toolSetupChanged)) { _ in toolSetup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in toolSetup.refresh() }
        .onChange(of:section) { if $0 == .tools { toolSetup.refresh() } }
        .onChange(of:wheelSound) { UserDefaults.standard.set($0,forKey:"sound") }
        .onChange(of:automaticUpdates) { if $0 { UpdateChecker.shared.start() } }
        .onChange(of:showMenuBarIcon) { _ in NotificationCenter.default.post(name:.menuBarIconChanged,object:nil) }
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
    // MARK: General

    private var general:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"General").padding(.bottom,4)
            WheelGuide()
            GroupBox("Appearance") {
                VStack(spacing:16) {
                    HStack { Text("Theme");Spacer();Picker("Theme",selection:$appAppearance) { Text("System").tag("system");Text("Light").tag("light");Text("Dark").tag("dark") }.labelsHidden().pickerStyle(.segmented).frame(width:230) }
                    HStack {
                        LText("Color")
                        Spacer()
                        HStack(spacing:2) {
                            ForEach(NarAccent.presets,id:\.hex) { preset in
                                Swatch(label:preset.name,selected:accent.uppercased() == preset.hex,action:{ accent=preset.hex }) { Color(cgColor:NarAccent.parse(preset.hex)) }
                            }
                            // The sixth swatch opens the color picker. It shows the custom color once one is chosen.
                            let custom = !NarAccent.presets.contains { $0.hex == accent.uppercased() }
                            Swatch(label:"Choose any color",selected:custom,action:{ AccentColorPanel.shared.show() }) {
                                if !custom { AngularGradient(colors:[.red,.orange,.yellow,.green,.blue,.purple,.red],center:.center) }
                                else { Color(cgColor:NarAccent.parse(accent)) }
                            }
                        }
                    }
                }.padding(10)
            }
            GroupBox("Startup") {
                VStack(alignment:.leading,spacing:14) {
                    switchRow("Open Nar when I log in",Binding(get:{launch},set:updateLaunch))
                    switchRow("Show the menu bar icon",$showMenuBarIcon)
                    if launchNeedsApproval { HStack { LText("Allow Nar in macOS Login Items.").font(.caption).foregroundStyle(.secondary);Spacer();Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(NarButtonStyle(.quiet,compact:true)) } }
                    if let launchError { LText(launchError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Updates") {
                VStack(alignment:.leading,spacing:14) {
                    switchRow("Check for updates automatically",$automaticUpdates)
                    HStack { Spacer(); Button("Check for Updates…") { NotificationCenter.default.post(name:.checkForUpdates,object:nil) }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Behavior") {
                VStack(alignment:.leading,spacing:14) {
                    switchRow("Show new files in Finder",$reveal)
                    switchRow("Sounds",$wheelSound)
                    switchRow("Trackpad taps",$wheelHaptics)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }

    // MARK: Wheel

    /// Everything Nar does outside its window: the drag wheel and window dragging.
    private var wheel:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"Wheel").padding(.bottom,4)
            GroupBox {
                switchRow("Use the drag wheel",$enabled)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Hold a key while dragging") {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(WheelShortcut.allCases) { wheel in HStack {
                        LText(wheel.title);Spacer()
                        Picker(LocalizedStringKey(wheel.title),selection:shortcut(wheel)) { ForEach(ModifierPreferences.available(for:wheel)) { chord in Text("\(chord.symbols)  \(chord.title)").tag(chord.rawValue) } }.labelsHidden().frame(maxWidth:240)
                    } }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Menu order when you scroll") {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(Array(wheelOrder.enumerated()),id:\.element) { index,mode in
                        HStack(spacing:10) {
                            Text(verbatim:"\(index+1)").font(.system(size:12,weight:.semibold).monospacedDigit()).foregroundStyle(.secondary).frame(width:16)
                            LText(WheelMenus.title(mode));Spacer()
                            Button { moveWheel(index,by:-1) } label:{ Image(systemName:"chevron.up") }.disabled(index == 0).help(L10n.text("Move up")).accessibilityLabel(L10n.text("Move \(WheelMenus.title(mode)) up"))
                            Button { moveWheel(index,by:1) } label:{ Image(systemName:"chevron.down") }.disabled(index == wheelOrder.count-1).help(L10n.text("Move down")).accessibilityLabel(L10n.text("Move \(WheelMenus.title(mode)) down"))
                        }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Appearance") {
                VStack(alignment:.leading,spacing:14) {
                    HStack { Text("Wheel style");Spacer();Picker("Wheel style",selection:$fanTheme) { Text("Glass").tag("glass");Text("Solid").tag("metallic") }.labelsHidden().pickerStyle(.segmented).frame(width:230) }
                    HStack { Text("Wheel size");Spacer();Slider(value:$wheelScale,in:0.85...1.4).frame(width:180);Text(Int(wheelScale*100),format:.percent).monospacedDigit().frame(width:44,alignment:.trailing) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Float") {
                HStack(spacing:12) {
                    LText("When you send files to Float");Spacer()
                    Picker("When you send files to Float",selection:$floatBehavior) { Text("Add to the open Float").tag("addToExisting");Text("Open a new Float").tag("createNew") }.labelsHidden().frame(maxWidth:240)
                }.padding(10)
            }
            GroupBox("Window dragging") {
                VStack(alignment:.leading,spacing:13) {
                    switchRow("Arrange windows while dragging",$windowManagementEnabled)
                    if windowManagementEnabled {
                        if !windowAccessibility {
                            HStack {
                                LText("Nar needs \(WindowManagementController.permissionName) permission to move windows.").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Allow…") { WindowManagementController.requestAccess() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                            }
                        } else { Label(L10n.text("Permission given"),systemImage:"checkmark.circle").font(.caption).foregroundStyle(.secondary) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            .onReceive(Timer.publish(every:2,on:.main,in:.common).autoconnect()) { _ in windowAccessibility=AXIsProcessTrusted() }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }

    // MARK: Tools

    private var tools:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"Tools").padding(.bottom,4)
            GroupBox("Conversion tools") {
                VStack(alignment:.leading,spacing:14) {
                    toolRow("Media tools",toolSetup.status.mediaReady,canRemove:ExternalToolSetup.manages(.media)) {
                        Button("Install") { toolSetup.install(.media) }.disabled(toolSetup.working)
                    } onRemove:{ confirmRemove = .media }
                    Divider()
                    toolRow("Office tools",toolSetup.status.officeReady,canRemove:ExternalToolSetup.manages(.office)) {
                        Button("Install") { toolSetup.install(.office) }.disabled(toolSetup.working)
                    } onRemove:{ confirmRemove = .office }
                    if toolSetup.status.mediaReady,ExternalToolSetup.managesYtDlp,!toolSetup.working {
                        HStack {
                            Spacer()
                            Button("Update yt-dlp…") { toolSetup.updateYtDlp() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                        }
                    }
                    if toolSetup.working {
                        VStack(alignment:.leading,spacing:8) {
                            LText(toolSetup.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            if let value=toolSetup.fraction { ProgressView(value:value) }
                            else { ProgressView().controlSize(.small) }
                            Button("Cancel") { toolSetup.cancel() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    } else if let problem=toolSetup.problem {
                        Text(verbatim:problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Player") {
                NarplayerSetupRow().padding(10)
            }
            GroupBox("Default apps") {
                VStack(alignment:.leading,spacing:14) {
                    HStack(spacing:12) {
                        LText("Open folders in");Spacer()
                        Picker("Open folders in",selection:Binding(get:{terminalApplication},set:{ value in
                            if value == "choose" { if let id=DefaultApps.chooseApp() { terminalApplication=id } } else { terminalApplication=value }
                        })) {
                            ForEach(DefaultApps.installedTerminals,id:\.id) { app in Text(verbatim:app.name).tag(app.id) }
                            Divider()
                            Text("Other app…").tag("choose")
                        }.labelsHidden().frame(maxWidth:240)
                    }
                    HStack(spacing:12) {
                        LText("Show photo places in");Spacer()
                        Picker("Show photo places in",selection:$mapsApplication) { ForEach(DefaultApps.Maps.allCases,id:\.rawValue) { LText($0.title).tag($0.rawValue) } }.labelsHidden().frame(maxWidth:240)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
    }
    private func toolRow<Content:View>(_ title:String,_ ready:Bool,canRemove:Bool=false,@ViewBuilder action:()->Content,onRemove:@escaping()->Void={})->some View {
        HStack(spacing:12) {
            Image(systemName:ready ? "checkmark.circle.fill":"circle.dashed")
                .font(.system(size:14)).foregroundStyle(ready ? NarPalette.forest:.secondary)
            LText(title).font(.system(size:13,weight:.medium))
            Spacer(minLength:8)
            if ready {
                Text(L10n.text("Installed")).font(.system(size:11,weight:.medium)).foregroundStyle(NarPalette.forest)
                if canRemove {
                    Button(L10n.text("Remove…")) { onRemove() }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(toolSetup.working)
                }
            } else { action() }
        }
    }

    // MARK: About

    private var about:some View {
        ScrollView { VStack(spacing:22) {
            AboutSettingsView()
            HStack(spacing:18) {
                Button("Report an issue") { NSWorkspace.shared.open(URL(string:"https://github.com/antalaga/nar/issues")!) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                Button("Source code") { NSWorkspace.shared.open(URL(string:"https://github.com/antalaga/nar")!) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                Button("Versions and licenses") { showsLicenses=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Diagnostics.text,forType:.string)
                }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }.font(.callout)
            Divider().frame(width:220)
            Button("Quit Nar") { NarQuit.quit() }.buttonStyle(NarButtonStyle(.secondary))
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
        .sheet(isPresented:$showsLicenses) { LicensesView() }
    }
    private var removeTitle:String {
        switch confirmRemove {
        case .media:return L10n.text("Remove the media tools?")
        case .office:return L10n.text("Remove the office tools?")
        case nil:return ""
        }
    }
    /// Defaults for each file type Nar saves: the quality and options it uses every time you convert to it.
    private var formats:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"Formats").padding(.bottom,4)
            FormatsSettingsPage(preferences:preferences)
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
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
    case general="General",wheel="Wheel",formats="Formats",tools="Tools",ai="AI",text="Text",activity="Activity",about="About"
    var id:String { rawValue }
    }

/// Shared look for the General page and each format page.
private enum FormatRows {
    static func row<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View { HStack(alignment:.center,spacing:12) { LText(title);Spacer(minLength:8);content().frame(maxWidth:260) } }
    static func heightTitle(_ height:Int)->String { height == 0 ? L10n.text("Original"):height == 2160 ? "4K":"\(height)p" }
    static let heights=[2160,1080,720,480]
    static let bitrates=[128,192,256,320]
    static func onOff(_ value:Bool)->String { L10n.text(value ? "On":"Off") }
    static func renameTitle(_ value:Bool)->String { L10n.text(value ? "Rename":"Keep the name") }
}

/// Lets the owner build a file name from parts of the capture date and the original name.
private struct RenamePatternEditor:View {
    @Binding var pattern:String
    private static let parts:[(String,String)]=[("Year","{year}"),("Month","{month}"),("Day","{day}"),("Hour","{hour}"),("Minute","{minute}"),("Second","{second}"),("Original name","{name}")]
    static let sample=CaptureTime(year:2024,month:5,day:12,hour:14,minute:30,second:5)
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("Name pattern",text:$pattern).textFieldStyle(.roundedBorder).font(.system(size:12,design:.monospaced))
            HStack(spacing:6) {
                LText("Add:").font(.caption).foregroundStyle(.secondary)
                ForEach(Self.parts,id:\.1) { part in
                    Button { pattern += part.1 } label:{ LText(part.0).font(.caption) }.buttonStyle(NarButtonStyle(.quiet,compact:true)).help(part.1)
                }
            }
            RenameExample(pattern:pattern)
        }.padding(.leading,2)
    }
}
/// One line that shows what a name pattern does to a sample file.
private struct RenameExample:View {
    let pattern:String
    var body:some View {
        HStack(spacing:6) {
            LText("Example:").font(.caption).foregroundStyle(.secondary)
            if let name=NamePattern.render(pattern,time:RenamePatternEditor.sample,name:"IMG_1234") {
                Text(verbatim:"IMG_1234.jpg  →  \(name).jpg").font(.system(size:11,design:.monospaced))
            }
        }
    }
}

/// The Formats tab: one short page of choices that every conversion uses.
private struct FormatsSettingsPage:View {
    @ObservedObject var preferences:FormatPreferences
    @AppStorage(ConversionOriginal.key) private var conversionOriginal=ConversionOriginal.trash
    @State private var confirmReset=false
    /// Set when the owner picks Custom, so the editor stays open even if the pattern matches a ready-made one.
    @State private var customName=false
    /// Keep the name, one of the ready-made patterns, or Custom.
    private var nameChoice:Binding<String> {
        Binding(get:{
            let general=preferences.general
            if !general.rename { return "keep" }
            if customName || !NamePattern.presets.contains(where:{ $0.pattern == general.renamePattern }) { return "custom" }
            return general.renamePattern
        },set:{ value in
            var general=preferences.general
            switch value {
            case "keep":general.rename=false;customName=false
            case "custom":general.rename=true;customName=true
            default:general.rename=true;general.renamePattern=value;customName=false
            }
            preferences.saveGeneral(general)
        })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            PresetMenu(preferences: preferences) { customName = false }
            GroupBox("Saving") {
                VStack(alignment:.leading,spacing:14) {
                    FormatRows.row("Original photo, video or song") {
                        Picker("The original file",selection:$conversionOriginal) {
                            Text(L10n.text("Move to the Trash")).tag(ConversionOriginal.trash)
                            Text(L10n.text("Keep it")).tag(ConversionOriginal.keep)
                        }.labelsHidden().accessibilityIdentifier("SettingsConversionOriginal")
                    }
                    FormatRows.row("Name of photos and videos") {
                        Picker("Name of photos and videos",selection:nameChoice) {
                            Text(L10n.text("Keep the name")).tag("keep")
                            Divider()
                            ForEach(NamePattern.presets,id:\.pattern) { preset in
                                Text(verbatim:L10n.text(preset.title)+"  ·  "+(NamePattern.render(preset.pattern,time:RenamePatternEditor.sample,name:"IMG_1234") ?? "")).tag(preset.pattern)
                            }
                            Divider()
                            Text(L10n.text("Custom…")).tag("custom")
                        }.labelsHidden()
                    }
                    if preferences.general.rename {
                        if nameChoice.wrappedValue == "custom" { RenamePatternEditor(pattern:general(\.renamePattern)) }
                        else { RenameExample(pattern:preferences.general.renamePattern) }
                        LText("Uses the date the photo or video was taken. A file without that date keeps its name.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Photos") {
                VStack(alignment:.leading,spacing:14) {
                    FormatRows.row("Quality") { Picker("Quality",selection:general(\.quality)) { ForEach(OutputQuality.allCases) { LText($0.title).tag($0) } }.labelsHidden() }
                    HStack(spacing:12) { LText("Keep date, place and camera");Spacer();Toggle("Keep date, place and camera",isOn:general(\.preserveMetadata)).labelsHidden() }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Video and sound") {
                VStack(alignment:.leading,spacing:14) {
                    FormatRows.row("Video size") { Picker("Video size",selection:general(\.videoMaxHeight)) { Text(FormatRows.heightTitle(0)).tag(0);ForEach(FormatRows.heights,id:\.self) { Text(FormatRows.heightTitle($0)).tag($0) } }.labelsHidden() }
                    FormatRows.row("Sound quality") { Picker("Sound quality",selection:general(\.audioBitrate)) { ForEach(FormatRows.bitrates,id:\.self) { Text("\($0) kbps").tag($0) } }.labelsHidden() }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("Compress") {
                VStack(alignment:.leading,spacing:14) {
                    FormatRows.row("Photos") { Picker("Photo compression",selection:Binding(get:{CompressionLevel(stored:preferences.imageCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultImageCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
                    FormatRows.row("Videos") { Picker("Video compression",selection:Binding(get:{CompressionLevel(stored:preferences.videoCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultVideoCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            GroupBox("PDF to Word, Pages or EPUB") {
                VStack(alignment:.leading,spacing:14) {
                    FormatRows.row("Word and Pages") { Picker("Word and Pages",selection:general(\.documentLayout)) { Text(L10n.text("Text I can edit")).tag("editable");Text(L10n.text("Pages as they look")).tag("preservePages") }.labelsHidden() }
                    FormatRows.row("EPUB") { Picker("EPUB",selection:general(\.epubLayout)) { Text(L10n.text("Text that flows")).tag("reflowable");Text(L10n.text("Pages as they look")).tag("fixed") }.labelsHidden() }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            HStack { Spacer();Button(L10n.text("Return to Defaults")) { confirmReset=true }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
        }
        .confirmationDialog(L10n.text("Return all format choices to their defaults?"),isPresented:$confirmReset) {
            Button(L10n.text("Return to Defaults"),role:.destructive) { preferences.restoreGeneralDefaults();conversionOriginal=ConversionOriginal.trash;customName=false }
        }
    }
    private func general<T>(_ key:WritableKeyPath<GeneralFormatSettings,T>)->Binding<T> {
        Binding(get:{preferences.general[keyPath:key]},set:{value in var g=preferences.general;g[keyPath:key]=value;preferences.saveGeneral(g)})
    }
}

private struct AboutSettingsView:View {
    private var version:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Development" }
    var body:some View {
        VStack(spacing:14) {
            NarMark(size:96,happy:true)
            Text("Nar").font(.system(size:32,weight:.bold,design:.rounded))
            Text("Version \(version)").foregroundStyle(.secondary)
        }.padding(.top,30).frame(maxWidth:.infinity)
    }
}
