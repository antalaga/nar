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
    @State private var selectedFormat=FormatPreferenceItem.generalID
    @State private var showsLicenses=false
    @State private var confirmRemove:ToolGroup?
    @State private var formatSearch=""
    @ObservedObject private var preferences=FormatPreferences.shared
    @AppStorage("enabled") private var enabled=true
    @AppStorage("reveal") private var reveal=true
    @AppStorage("wheelScale") private var wheelScale=1.0
    @AppStorage("conversionFanTheme") private var fanTheme="glass"
    @AppStorage(UpdateChecker.automaticKey) private var automaticUpdates=true
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon=false
    @AppStorage(NarAccent.key) private var accent=NarAccent.presets[0].hex
    @AppStorage("soundsAndHapticsEnabled") private var feedback=true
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
                case .wheel:wheel
                case .formats:formats
                case .tools:tools
                case .ai:AIConnectionSettingsView()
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
        .onChange(of:feedback) { UserDefaults.standard.set($0,forKey:"sound") }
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
                    switchRow("Sounds and trackpad taps",$feedback)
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
        VStack(alignment:.leading,spacing:0) {
            NarPageHeading(title:"Formats")
                .padding(.horizontal,26).padding(.top,6).padding(.bottom,16)
            HStack(spacing:0) {
                VStack(spacing:0) {
                    TextField("Search formats",text:$formatSearch).textFieldStyle(.roundedBorder).padding(12)
                    ScrollView {
                        VStack(alignment:.leading,spacing:2) {
                            if formatSearch.isEmpty || L10n.text("All formats").localizedCaseInsensitiveContains(formatSearch) { generalRow.padding(.top,4) }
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
                Group {
                    if selectedFormat == FormatPreferenceItem.generalID { GeneralFormatSettingsView(preferences:preferences) }
                    else { FormatSettingsDetail(format:FormatPreferenceItem.all.first{$0.id==selectedFormat} ?? FormatPreferenceItem.all[0],preferences:preferences) }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }.frame(maxHeight:.infinity).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
                .padding(.horizontal,26).padding(.bottom,22)
        }.frame(maxHeight:.infinity,alignment:.top)
    }
    private var generalRow:some View {
        let selected=selectedFormat == FormatPreferenceItem.generalID
        return Button { selectedFormat=FormatPreferenceItem.generalID } label:{
            HStack(spacing:6) {
                Image(systemName:"slider.horizontal.3").font(.system(size:11))
                LText("All formats").font(.system(size:12,weight:selected ? .semibold:.medium,design:.rounded))
                Spacer()
            }.padding(.horizontal,10).padding(.vertical,6)
                .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                .background(selected ? Color.nar.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                .contentShape(RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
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
    case general="General",wheel="Wheel",formats="Formats",tools="Tools",ai="AI",about="About"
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
    private static let sample=CaptureTime(year:2024,month:5,day:12,hour:14,minute:30,second:5)
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("Name pattern",text:$pattern).textFieldStyle(.roundedBorder).font(.system(size:12,design:.monospaced))
            HStack(spacing:6) {
                LText("Add:").font(.caption).foregroundStyle(.secondary)
                ForEach(Self.parts,id:\.1) { part in
                    Button { pattern += part.1 } label:{ LText(part.0).font(.caption) }.buttonStyle(NarButtonStyle(.quiet,compact:true)).help(part.1)
                }
            }
            HStack(spacing:6) {
                LText("Example:").font(.caption).foregroundStyle(.secondary)
                if let name=NamePattern.render(pattern,time:Self.sample,name:"IMG_1234") {
                    Text(verbatim:"IMG_1234.jpg  →  \(name).jpg").font(.system(size:11,design:.monospaced))
                }
            }
        }.padding(.leading,2)
    }
}

/// What every format uses unless its own page picks another value.
private struct GeneralFormatSettingsView:View {
    @ObservedObject var preferences:FormatPreferences
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            VStack(alignment:.leading,spacing:6) {
                LText("All formats").font(.system(size:20,weight:.bold,design:.rounded)).tracking(-0.4)
            }
            GroupBox { VStack(alignment:.leading,spacing:18) {
                HStack { LText("Converting").font(.headline);Spacer();Button("Reset") { preferences.restoreGeneralDefaults() }.controlSize(.small) }
                Divider()
                HStack(spacing:12) { LText("Rename converted photos and videos");Spacer();Toggle("Rename converted photos and videos",isOn:general(\.rename)).labelsHidden() }
                if preferences.general.rename { RenamePatternEditor(pattern:general(\.renamePattern)) }
                FormatRows.row("Quality") { Picker("Quality",selection:general(\.quality)) { ForEach(OutputQuality.allCases) { LText($0.title).tag($0) } }.labelsHidden() }
                HStack(spacing:12) { LText("Keep photo details (date, place, camera)");Spacer();Toggle("Keep photo details",isOn:general(\.preserveMetadata)).labelsHidden() }
                FormatRows.row("Video size") { Picker("Video size",selection:general(\.videoMaxHeight)) { Text(FormatRows.heightTitle(0)).tag(0);ForEach(FormatRows.heights,id:\.self) { Text(FormatRows.heightTitle($0)).tag($0) } }.labelsHidden() }
                FormatRows.row("Audio quality") { Picker("Audio quality",selection:general(\.audioBitrate)) { ForEach(FormatRows.bitrates,id:\.self) { Text("\($0) kbps").tag($0) } }.labelsHidden() }
            }.padding(12) }
            GroupBox { VStack(alignment:.leading,spacing:17) {
                LText("Compress").font(.headline)
                Divider()
                FormatRows.row("Photos") { Picker("Photo compression",selection:Binding(get:{CompressionLevel(stored:preferences.imageCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultImageCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
                FormatRows.row("Photo size") { Picker("Photo size",selection:Binding(get:{preferences.imageCompressionSize},set:{preferences.setCompression($0,key:"defaultImageCompressionSize")})) { Text("Keep original dimensions").tag("original");Text("Large · 2560 px").tag("large");Text("Medium · 1920 px").tag("medium");Text("Small · 1280 px").tag("small") }.labelsHidden() }
                FormatRows.row("Videos") { Picker("Video compression",selection:Binding(get:{CompressionLevel(stored:preferences.videoCompressionStrength).rawValue},set:{preferences.setCompression($0,key:"defaultVideoCompressionStrength")})) { ForEach(CompressionLevel.allCases,id:\.self) { LText($0.title).tag($0.rawValue) } }.labelsHidden() }
            }.padding(12) }
            Spacer(minLength:12)
        }.padding(14) }
    }
    private func general<T>(_ key:WritableKeyPath<GeneralFormatSettings,T>)->Binding<T> {
        Binding(get:{preferences.general[keyPath:key]},set:{value in var g=preferences.general;g[keyPath:key]=value;preferences.saveGeneral(g)})
    }
}

private struct FormatSettingsDetail:View {
    let format:FormatPreferenceItem
    @ObservedObject var preferences:FormatPreferences
    private var isVideo:Bool { ["mp4","mov","mkv","webm","avi","wmv"].contains(format.id) }
    private var hasQuality:Bool { ["jpg","webp","heic","avif"].contains(format.id) || isVideo }
    private var hasMetadata:Bool { ["jpg","png","webp","heic","tiff","avif"].contains(format.id) }
    private var hasDatedName:Bool { FormatPreferenceItem.takesCaptureDateName(format.id) }
    private var hasAudioBitrate:Bool { ["mp3","m4a","ogg","opus","wma"].contains(format.id) }
    private var hasDepth:Bool { ["wav","aiff"].contains(format.id) }
    private var hasCompression:Bool { ["flac","zip","gz"].contains(format.id) }
    private var hasLayout:Bool { ["docx","pages","epub"].contains(format.id) }
    private var hasControls:Bool { hasQuality || hasMetadata || hasDatedName || hasAudioBitrate || hasDepth || hasCompression || hasLayout || format.id=="gif" }
    var body:some View {
        let general=preferences.general
        ScrollView { VStack(alignment:.leading,spacing:20) {
            VStack(alignment:.leading,spacing:6) {
                LText(format.isInputOnly ? format.title:"Saving as \(format.title)").font(.system(size:20,weight:.bold,design:.rounded)).tracking(-0.4)
                if let note=format.compatibilityLabel { LText(note).font(.caption).foregroundStyle(.secondary) }
            }
            if !format.isInputOnly && hasControls {
                GroupBox { VStack(alignment:.leading,spacing:18) {
                    HStack { LText("Converting").font(.headline);Spacer();Button("Reset") { preferences.restoreDefaults(for:format.id) }.controlSize(.small).help(L10n.text("Use the All formats settings again")) }
                    Divider()
                    if hasDatedName {
                        row("File name") { overridePicker("File name",profile(\.rename),general:FormatRows.renameTitle(general.rename),choices:[false,true],title:FormatRows.renameTitle) }
                        if preferences.profile(for:format.id).rename == true {
                            RenamePatternEditor(pattern:Binding(get:{preferences.profile(for:format.id).renamePattern ?? general.renamePattern},set:{value in var p=preferences.profile(for:format.id);p.renamePattern=value;preferences.save(p,for:format.id)}))
                        }
                    }
                    if hasQuality { row("Quality") { overridePicker("Quality",profile(\.quality),general:L10n.text(general.quality.title),choices:OutputQuality.allCases,title:{L10n.text($0.title)}) } }
                    if hasMetadata { row("Keep photo details") { overridePicker("Keep photo details",profile(\.preserveMetadata),general:FormatRows.onOff(general.preserveMetadata),choices:[true,false],title:FormatRows.onOff) } }
                    if hasAudioBitrate { row("Audio quality") { overridePicker("Audio quality",profile(\.audioBitrate),general:"\(general.audioBitrate) kbps",choices:FormatRows.bitrates,title:{"\($0) kbps"}) } }
                    if hasDepth { row("Sample depth") { Picker("Sample depth",selection:profile(\.audioSampleDepth)) { Text("Match Source").tag("matchSource");Text("16-bit integer").tag("pcm16");Text("24-bit integer").tag("pcm24");Text("32-bit integer").tag("pcm32");Text("32-bit float").tag("float32") }.labelsHidden() } }
                    if isVideo { row("Video size") { overridePicker("Video size",profile(\.videoMaxHeight),general:FormatRows.heightTitle(general.videoMaxHeight),choices:[0]+FormatRows.heights,title:FormatRows.heightTitle) } }
                    if hasCompression { row("Compression") { compressionPicker(profile(\.compressionPreset)) } }
                    if format.id=="gif" {
                        row("Frame rate") { Picker("GIF frame rate",selection:profile(\.gifFrameRate)) { ForEach([10,15,24],id:\.self) { Text("\($0) fps").tag($0) } }.labelsHidden() }
                        row("Maximum width") { Picker("GIF maximum width",selection:profile(\.gifMaxWidth)) { ForEach([480,960,1280],id:\.self) { Text("\($0) px").tag($0) } }.labelsHidden() }
                        row("Compression") { compressionPicker(profile(\.compressionPreset)) }
                    }
                    if ["docx","pages"].contains(format.id) { row("PDF layout") { Picker("PDF output layout",selection:profile(\.pdfOfficeLayout)) { Text("Editable paragraphs and tables").tag("editable");Text("Preserve original pages").tag("preservePages") }.labelsHidden() } }
                    if format.id=="epub" { row("PDF layout") { Picker("EPUB layout",selection:profile(\.epubLayout)) { Text("Reflowable text").tag("reflowable");Text("Preserve original pages").tag("fixed") }.labelsHidden() } }
                }.padding(12) }
            }
            Spacer(minLength:12)
        }.padding(14) }.id(format.id)
    }
    /// The first choice follows General and shows its current value; the others are this format's own.
    private func overridePicker<T:Hashable>(_ label:String,_ selection:Binding<T?>,general:String,choices:[T],title:@escaping (T)->String)->some View {
        Picker(LocalizedStringKey(label),selection:selection) {
            Text(verbatim:L10n.text("Same as all")+" · "+general).tag(T?.none)
            Divider()
            ForEach(choices,id:\.self) { Text(verbatim:title($0)).tag(T?.some($0)) }
        }.labelsHidden()
    }
    private func profile<T>(_ key:WritableKeyPath<OutputFormatProfile,T>)->Binding<T> {
        Binding(get:{preferences.profile(for:format.id)[keyPath:key]},set:{value in var p=preferences.profile(for:format.id);p[keyPath:key]=value;preferences.save(p,for:format.id)})
    }
    private func row<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View { FormatRows.row(title,content:content) }
    private func compressionPicker(_ binding:Binding<String>)->some View { Picker("Compression",selection:binding) { Text("Faster").tag("fast");Text("Balanced").tag("balanced");Text("Smallest").tag("maximum") }.labelsHidden() }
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
