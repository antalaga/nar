import AppKit
import SwiftUI
import NarCore
import UniformTypeIdentifiers
import NarUpdates

/// The one Nar window. A sidebar picks the job; each screen does that one job.
struct MainView:View {
    @ObservedObject var state:AppState
    @ObservedObject var updater:AppUpdater
    @ObservedObject var download:WebDownloadModel
    @AppStorage("enabled") private var enabled=true
    @State private var toolsReady=ExternalToolSetup.status.ready
    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            Group {
                switch state.section {
                case .convert:FileJobPage(state:state,job:.convert)
                case .edit:FileJobPage(state:state,job:.edit)
                case .download:WebDownloadView(model:download,state:state,embedded:true)
                case .library:LibraryPage(state:state)
                case .settings:SettingsView(updater:updater,section:$state.settingsSection)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).id(state.section).transition(.opacity)
        }.frame(minWidth:780,minHeight:580).background(NarPalette.canvas).tint(.nar).narAnimation(value:state.section)
            .onReceive(NotificationCenter.default.publisher(for:.toolSetupChanged)) { _ in toolsReady=ExternalToolSetup.status.ready }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in toolsReady=ExternalToolSetup.status.ready }
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:22) {
            HStack(spacing:9) { NarMark(size:30);Text("Nar").font(.system(size:17,weight:.bold,design:.rounded)).tracking(-0.4) }.padding(.horizontal,8)
            VStack(spacing:4) { ForEach(MainSection.allCases.filter{$0 != .settings}) { sidebarRow($0) } }
            Spacer()
            VStack(alignment:.leading,spacing:10) {
                // Paused is a state the user set from the menu bar; say so where they look.
                if !enabled {
                    VStack(alignment:.leading,spacing:6) {
                        LText("Nar is paused").font(.system(size:11,weight:.semibold,design:.rounded))
                        LText("The drag wheel and window arranging are off.").font(.system(size:10)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Button("Resume") { enabled=true }.buttonStyle(NarButtonStyle(.secondary,compact:true))
                    }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(NarPalette.inset,in:RoundedRectangle(cornerRadius:12))
                }
                if Bundle.main.object(forInfoDictionaryKey:"NarExternalTools") as? Bool == true, !toolsReady {
                    Button("Finish setup") { NotificationCenter.default.post(name:.showToolSetup,object:nil) }.buttonStyle(NarButtonStyle(.primary,compact:true))
                }
                sidebarRow(.settings)
            }
        }.padding(.horizontal,14).padding(.top,44).padding(.bottom,16).frame(width:196).background(NarPalette.inset.opacity(0.6))
    }
    private func sidebarRow(_ item:MainSection)->some View {
        let selected=state.section==item
        return Button { state.section=item } label:{
            HStack(spacing:10) { Image(systemName:item.symbol).frame(width:19);LText(item.rawValue).lineLimit(1);Spacer() }
                .font(.system(size:12,weight:selected ? .semibold:.medium,design:.rounded))
                .foregroundStyle(selected ? NarPalette.forest:Color.secondary)
                .padding(.horizontal,12).padding(.vertical,10)
                .background(selected ? NarPalette.sage:Color.clear,in:RoundedRectangle(cornerRadius:11))
                .contentShape(RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
            .help(item.key.map{"⌘"+$0} ?? "⌘,")
    }
}

/// Convert and Edit share one shape: pick files, then pick the one thing to do with them.
private struct FileJobPage:View {
    enum Job { case convert,edit }
    @ObservedObject var state:AppState
    let job:Job
    @AppStorage("convertKey") private var convertKey="shift"
    @AppStorage("toolsKey") private var toolsKey="command"
    @State private var targeted=false
    private var formats:[String] { FeatureCatalog.formats(for:state.inputs) }
    private var tools:[ToolKind] { FeatureCatalog.tools(for:state.inputs) }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                NarPageHeading(title:job == .convert ? "Convert":"Edit",subtitle:job == .convert ? "Save files in another format. Your originals stay as they are.":"Crop, compress, trim, merge and more. Nar saves an edited copy.")
                filesCard.narEntrance()
                if !state.inputs.isEmpty { choices.narEntrance(delay:0.05) }
                if state.working || state.error != nil { JobProgressView(state:state) }
            }.padding(.horizontal,32).padding(.top,44).padding(.bottom,28)
        }.narAnimation(value:state.inputs.isEmpty).narAnimation(value:state.working)
    }
    private var filesCard:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:22) {
                VStack(alignment:.leading,spacing:10) {
                    title.font(.system(size:21,weight:.bold,design:.rounded)).tracking(-0.4).lineLimit(2).textSelection(.enabled)
                    subtitle.font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if state.inputs.isEmpty {
                        HStack(spacing:9) {
                            Button { state.onChooseFiles?() } label:{Label("Choose files",systemImage:"plus").lineLimit(1).fixedSize()}
                                .buttonStyle(NarButtonStyle(.primary)).disabled(state.working)
                            Button { state.pasteContent() } label:{ LText("Paste").lineLimit(1).fixedSize() }
                                .buttonStyle(NarButtonStyle(.secondary)).help("⌘V").disabled(state.working)
                        }.padding(.top,4)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if state.inputs.isEmpty { FileGarden(targeted:targeted,selected:false).frame(width:150,height:140).accessibilityHidden(true) }
            }
            if state.inputs.isEmpty {
                LText(job == .convert ? "Tip: hold \(chord(convertKey)) while you drag files in Finder to convert them without opening Nar.":"Tip: hold \(chord(toolsKey)) while you drag files in Finder to open the tools without opening Nar.")
                    .font(.system(size:11)).foregroundStyle(.secondary)
            } else {
                HStack(spacing:8) {
                    // One file is already named in the title; chips only help when there are several.
                    if state.inputs.count>1 { ForEach(Array(state.inputs.prefix(3)),id:\.self) { url in
                        HStack(spacing:6) {
                            AsyncFileArtwork(url:url).frame(width:17,height:17)
                            Text(url.lastPathComponent).font(.system(size:10,weight:.medium)).lineLimit(1)
                            Button { state.inputs.removeAll{$0==url} } label:{Image(systemName:"xmark").font(.system(size:8,weight:.bold))}
                                .buttonStyle(.plain).help("Remove \(url.lastPathComponent) from selection").accessibilityLabel("Remove \(url.lastPathComponent)").disabled(state.working)
                        }.padding(.horizontal,9).padding(.vertical,7).background(NarPalette.canvas,in:RoundedRectangle(cornerRadius:9))
                    } }
                    if state.inputs.count>3 { Text("+\(state.inputs.count-3)").font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength:0)
                    Button("Choose other files") { state.onChooseFiles?() }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(state.working)
                    Button("Clear") { state.inputs=[] }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(state.working)
                }
            }
        }.padding(24).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:24,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:24,style:.continuous).strokeBorder(targeted ? Color.nar:NarPalette.border,style:StrokeStyle(lineWidth:targeted ? 2:1,dash:targeted ? [7,5]:[])))
            .shadow(color:Color.nar.opacity(targeted ? 0.10:0),radius:20,y:6)
            .scaleEffect(targeted && NarMotion.enabled ? 1.008:1).narAnimation(value:targeted)
            .onDrop(of:WebLinkPayload.providerTypes,isTargeted:$targeted,perform:receiveDrop)
    }
    @ViewBuilder private var title:some View {
        if targeted { LText("Drop to add files") }
        else if state.inputs.isEmpty { LText("Add files") }
        else if state.inputs.count==1 { Text(verbatim:state.inputs[0].lastPathComponent) }
        else { LText("\(state.inputs.count) files selected") }
    }
    @ViewBuilder private var subtitle:some View {
        if state.inputs.isEmpty { LText("Choose files, paste them, or drag them here.") }
        else if state.inputs.count==1 { Text(verbatim:state.inputs[0].deletingLastPathComponent().abbreviatingWithTildeInPath) }
        else { LText(job == .convert ? "Choose the new format.":"Choose a tool.") }
    }
    /// The page's single decision: a format to convert to, or a tool to open.
    @ViewBuilder private var choices:some View {
        VStack(alignment:.leading,spacing:12) {
            LText(job == .convert ? "Convert to":"Choose a tool").font(.system(size:15,weight:.bold,design:.rounded))
            if job == .convert {
                if formats.isEmpty { unavailable("Nar cannot convert these files.",other:tools.isEmpty ? nil:("Open Edit",.edit)) }
                else { LazyVGrid(columns:[GridItem(.adaptive(minimum:96),spacing:9)],alignment:.leading,spacing:9) {
                    ForEach(formats,id:\.self) { format in
                        Button { state.select(.convert(format)) } label:{ Text(verbatim:format=="gz" ? "GZIP":format.uppercased()).lineLimit(1).frame(maxWidth:.infinity) }
                            .buttonStyle(NarButtonStyle(.secondary)).disabled(state.working)
                    }
                } }
            } else {
                if tools.isEmpty { unavailable("Nar has no tools for these files.",other:formats.isEmpty ? nil:("Open Convert",.convert)) }
                else { LazyVGrid(columns:[GridItem(.adaptive(minimum:170),spacing:9)],alignment:.leading,spacing:9) {
                    ForEach(tools,id:\.self) { tool in
                        Button { state.select(.tool(tool)) } label:{
                            HStack(spacing:9) { Image(systemName:FeatureCatalog.toolSymbols[tool] ?? "wrench").frame(width:18);LText(FeatureCatalog.toolNames[tool] ?? tool.title).lineLimit(1);Spacer(minLength:0) }
                        }.buttonStyle(NarButtonStyle(.secondary)).disabled(state.working)
                    }
                } }
            }
        }
    }
    private func unavailable(_ message:String,other:(String,MainSection)?)->some View {
        HStack(spacing:12) {
            LText(message).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let other { Button(other.0) { state.section=other.1 }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
        }.padding(16).narCard(radius:16)
    }
    private func chord(_ key:String)->String { ModifierChord.legacy(key)?.symbols ?? key }
    private func receiveDrop(_ providers:[NSItemProvider])->Bool {
        guard !state.working else { return false }
        WebLinkPayload.urls(from:providers) { urls in
            guard !state.working else { return }
            if urls.first?.isFileURL == false { state.onWebDrop?(urls) }
            else if !urls.isEmpty { state.inputs=urls }
        }
        return !providers.isEmpty
    }
}

/// Every file Nar made, newest first.
private struct LibraryPage:View {
    @ObservedObject var state:AppState
    @FocusState private var searchFocused:Bool
    var body:some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    NarPageHeading(title:"Library",subtitle:"Every file Nar made. Preview it, use it again or show it in Finder.")
                    if !state.history.isEmpty { TextField("Search",text:$state.libraryQuery).textFieldStyle(.roundedBorder).focused($searchFocused) }
                    if let error=state.error {HStack{Label { LText(error) } icon:{ Image(systemName:"exclamationmark.circle") }.font(.caption).foregroundStyle(.orange);Spacer();Button("Dismiss"){state.error=nil}.buttonStyle(NarButtonStyle(.quiet,compact:true))}}
                    if state.history.isEmpty { empty }
                    else if state.filteredHistory.isEmpty { LText("No files match this search.").foregroundStyle(.secondary).padding(20) }
                    ForEach(state.filteredHistory) {job in
                        RecentFileRow(job:job,canReuse:!state.working,onPreview:{state.preview(job)},onReuse:{urls in guard !state.working else{return};state.inputs=urls;state.section = .convert})
                            .narCard(radius:16).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(state.selectedHistoryID==job.id ? Color.nar:Color.clear,lineWidth:1.5))
                            .contentShape(Rectangle()).onTapGesture {state.selectedHistoryID=job.id;searchFocused=false}.id(job.id)
                    }
                    if !state.filteredHistory.isEmpty { Text("↑ ↓ choose · Space preview · Return use again").font(.caption).foregroundStyle(.secondary) }
                }.padding(.horizontal,32).padding(.top,44).padding(.bottom,28)
            }.onChange(of:state.selectedHistoryID) { id in if let id {scroll.scrollTo(id)} }
        }.onChange(of:state.libraryFocusRequest) { _ in searchFocused=true }
    }
    /// The empty Library tells what will live here and offers the one step that fills it.
    private var empty:some View {
        VStack(spacing:12) {
            NarMark(size:54)
            LText("No files yet").font(.system(size:17,weight:.bold,design:.rounded))
            LText("Every file you convert, edit or download appears here.").font(.system(size:12)).foregroundStyle(.secondary)
            Button { state.section = .convert;state.onChooseFiles?() } label:{Label("Choose files",systemImage:"plus").lineLimit(1).fixedSize()}
                .buttonStyle(NarButtonStyle(.primary)).disabled(state.working).padding(.top,6)
        }.frame(maxWidth:.infinity).padding(.vertical,56)
    }
}

private struct RecentFileRow:View {
    let job:JobRecord
    let canReuse:Bool
    let onPreview:()->Void
    let onReuse:([URL])->Void
    @State private var hovered=false
    private var urls:[URL] { job.outputs.map{URL(fileURLWithPath:$0)} }
    private var available:[URL] { urls.filter{FileManager.default.fileExists(atPath:$0.path)} }
    var body:some View {
        HStack(spacing:12) {
            if let first=urls.first { AsyncFileArtwork(url:first).frame(width:29,height:29).padding(5).background(NarPalette.inset,in:RoundedRectangle(cornerRadius:11)) }
            VStack(alignment:.leading,spacing:4) {
                Text(urls.first?.lastPathComponent ?? job.title).font(.system(size:12,weight:.semibold)).lineLimit(1)
                HStack(spacing:3) { if available.isEmpty { Text("Moved or removed") } else { LText(job.title);Text("· \(job.date,format:.relative(presentation:.named))") } }.font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if urls.count>1 { Text("\(urls.count) files").font(.caption2).foregroundStyle(.secondary) }
            // A moved file offers nothing to do, so its row shows no dead buttons.
            if !available.isEmpty { actions }
        }.padding(.horizontal,10).padding(.vertical,8).background(hovered ? NarPalette.inset.opacity(0.75):Color.clear,in:RoundedRectangle(cornerRadius:14))
            .onHover{hovered=$0}.narAnimation(value:hovered)
    }
    @ViewBuilder private var actions:some View {
            Button(action:onPreview) {Image(systemName:"eye").font(.system(size:13))}.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(available.isEmpty).help("Preview").accessibilityLabel("Preview \(urls.first?.lastPathComponent ?? "result")")
            Button { onReuse(available) } label:{Image(systemName:"arrow.up.left").font(.system(size:12,weight:.medium))}
                .buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(available.isEmpty || !canReuse)
                .help(canReuse ? "Use these files again":"Available after the current task finishes")
                .accessibilityLabel("Use \(urls.first?.lastPathComponent ?? "result") again")
            Button { NSWorkspace.shared.activateFileViewerSelecting(available) } label:{Image(systemName:"folder").font(.system(size:13))}
                .buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(available.isEmpty).help("Show in Finder").accessibilityLabel("Show \(urls.first?.lastPathComponent ?? "result") in Finder")
    }
}
private struct FileGarden:View {
    let targeted:Bool;let selected:Bool
    var body:some View {
        ZStack {
            Circle().fill(NarPalette.sand).frame(width:144,height:144)
            card("PDF","doc.text.fill",NarPalette.forest).rotationEffect(.degrees(-16)).offset(x:-34,y:12)
            card("PNG","photo.fill",.nar).rotationEffect(.degrees(targeted ? 13:7)).offset(x:31,y:-2)
            NarMark(size:65,happy:selected || targeted).rotationEffect(.degrees(targeted ? -8:0)).offset(x:0,y:42)
        }.narAnimation(value:targeted).narAnimation(value:selected)
    }
    func card(_ title:String,_ symbol:String,_ color:Color)->some View {
        VStack(alignment:.leading,spacing:10) {
            Image(systemName:symbol).font(.system(size:23)).foregroundStyle(color)
            LText(title).font(.system(size:10,weight:.bold,design:.rounded)).foregroundStyle(color)
            Capsule().fill(color.opacity(0.18)).frame(width:37,height:4)
        }.padding(13).frame(width:77,height:103,alignment:.leading).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:15)).overlay(RoundedRectangle(cornerRadius:15).strokeBorder(color.opacity(0.12)))
            .shadow(color:.black.opacity(0.07),radius:12,y:5)
    }
}
private extension URL { var abbreviatingWithTildeInPath:String { (path as NSString).abbreviatingWithTildeInPath } }

struct JobProgressView:View {
    @ObservedObject var state:AppState
    var body:some View {
        VStack(spacing:10) {
            if state.working {
                VStack(alignment:.leading,spacing:12) {
                    HStack(spacing:10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment:.leading,spacing:4) { Text("Working…").font(.system(size:13,weight:.semibold,design:.rounded));LText(state.progressLabel).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if state.progressIsDeterminate { Text(Int(state.progress*100),format:.percent).font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(.secondary) }
                        Button("Cancel") { state.token.cancel() }.buttonStyle(NarButtonStyle(.secondary,compact:true))
                    }
                    JobProgressBar(state:state)
                }.padding(17).narCard(radius:18).transition(.opacity.combined(with:.move(edge:.top)))
            }
            if let error=state.error {
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                    VStack(alignment:.leading,spacing:4) { Text("Nar could not finish this task.").font(.system(size:12,weight:.semibold,design:.rounded));LText(error).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled) }
                    Spacer();Button { state.error=nil } label:{Image(systemName:"xmark")}.buttonStyle(NarButtonStyle(.quiet,compact:true)).accessibilityLabel("Dismiss error")
                }.padding(15).background(Color.orange.opacity(0.07)).background(NarPalette.canvas).clipShape(RoundedRectangle(cornerRadius:17)).transition(.opacity)
            }
        }.narAnimation(value:state.working).narAnimation(value:state.outputs.count).narAnimation(value:state.error != nil)
    }
}

/// Keep the complete tile as the button label; NSPopUpButton otherwise flattens it to an icon/title.
