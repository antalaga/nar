import AppKit
import SwiftUI
import NarCore
import UniformTypeIdentifiers
import NarUpdates

struct HomeView:View {
    @ObservedObject var state:AppState
    @ObservedObject var updater:AppUpdater
    @AppStorage("convertKey") private var convertKey="shift"
    @AppStorage("toolsKey") private var toolsKey="command"
    @AppStorage("actionsKey") private var actionsKey="control"
    @FocusState private var librarySearchFocused:Bool
    @State private var targeted=false
    @State private var historySearch=""
    @State private var allHistory=false
    @State private var toolsReady=ExternalToolSetup.status.ready
    private var formats:[String] { FeatureCatalog.formats(for:state.inputs) }
    private var tools:[ToolKind] { FeatureCatalog.tools(for:state.inputs) }
    private var recent:[JobRecord] {
        let filtered=state.history.filter { historySearch.isEmpty || AppLocalization.matches(([$0.title,AppLocalization.text($0.title,language:L10n.language)]+$0.outputs.map{URL(fileURLWithPath:$0).lastPathComponent}).joined(separator:" "),query:historySearch,language:L10n.language) }
        return Array(filtered.prefix(allHistory || !historySearch.isEmpty ? 50:3))
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                NarMark(size:34)
                Text("Nar").font(.system(size:19,weight:.bold,design:.rounded)).tracking(-0.5)
                Spacer()
                if Bundle.main.object(forInfoDictionaryKey:"NarExternalTools") as? Bool == true, !toolsReady {
                    Button("Finish setup") {NotificationCenter.default.post(name:.showToolSetup,object:nil)}
                        .buttonStyle(NarButtonStyle(.primary,compact:true))
                }
                Button("Home") {state.libraryVisible=false}.buttonStyle(NarButtonStyle(state.libraryVisible ? .quiet:.secondary,compact:true))
                Button("Library") {state.libraryVisible=true}.buttonStyle(NarButtonStyle(state.libraryVisible ? .secondary:.quiet,compact:true))
                Button { state.onSettings?() } label:{Image(systemName:"gearshape").font(.system(size:15))}
                    .buttonStyle(NarButtonStyle(.quiet,compact:true)).help("Settings").accessibilityLabel("Settings")
            }.padding(.horizontal,28).padding(.top,19).padding(.bottom,15)
                .onReceive(NotificationCenter.default.publisher(for:.toolSetupChanged)) { _ in toolsReady=ExternalToolSetup.status.ready }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in toolsReady=ExternalToolSetup.status.ready }
            if state.libraryVisible { libraryPage } else { ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    dropZone.narEntrance()
                    if state.working || state.error != nil || !state.outputs.isEmpty { JobProgressView(state:state) }
                    if !state.history.isEmpty { historySection.narEntrance(delay:0.08) }
                }.padding(.horizontal,28).padding(.bottom,24)
            }
        }
        }.frame(minWidth:700,minHeight:580).background(NarPalette.canvas).tint(.nar)
            .narAnimation(value:state.inputs.isEmpty).narAnimation(value:state.working)
            .onChange(of:state.libraryFocusRequest) { _ in librarySearchFocused=true }
    }
    private var libraryPage:some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text("Library").font(.system(size:26,weight:.bold,design:.rounded))
                    TextField("Search",text:$state.libraryQuery).textFieldStyle(.roundedBorder).focused($librarySearchFocused)
                    if let error=state.error {HStack{Label { LText(error) } icon:{ Image(systemName:"exclamationmark.circle") }.font(.caption).foregroundStyle(.orange);Spacer();Button("Dismiss"){state.error=nil}.buttonStyle(NarButtonStyle(.quiet,compact:true))}}
                    if state.history.isEmpty { libraryEmpty }
                    else if state.filteredHistory.isEmpty { LText("No files match this search.").foregroundStyle(.secondary).padding(20) }
                    ForEach(state.filteredHistory) {job in
                        RecentFileRow(job:job,canReuse:!state.working,onPreview:{state.preview(job)},onReuse:{urls in guard !state.working else{return};state.inputs=urls;state.libraryVisible=false})
                            .narCard(radius:16).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(state.selectedHistoryID==job.id ? Color.nar:Color.clear,lineWidth:1.5))
                            .contentShape(Rectangle()).onTapGesture {state.selectedHistoryID=job.id;librarySearchFocused=false}.id(job.id)
                    }
                    if !state.filteredHistory.isEmpty { Text("↑ ↓ choose · Space preview · Return use again").font(.caption).foregroundStyle(.secondary) }
                }.padding(28)
            }.onChange(of:state.selectedHistoryID) { id in if let id {scroll.scrollTo(id)} }
        }
    }
    /// The empty Library tells what will live here and offers the one step that fills it.
    private var libraryEmpty:some View {
        VStack(spacing:12) {
            NarMark(size:54)
            LText("No files yet").font(.system(size:17,weight:.bold,design:.rounded))
            LText("Every file you convert, edit or download appears here.").font(.system(size:12)).foregroundStyle(.secondary)
            Button { state.libraryVisible=false;state.onChooseFiles?() } label:{Label("Choose files",systemImage:"plus").lineLimit(1).fixedSize()}
                .buttonStyle(NarButtonStyle(.primary)).disabled(state.working).padding(.top,6)
        }.frame(maxWidth:.infinity).padding(.vertical,56)
    }
    private var dropZone:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:22) {
                VStack(alignment:.leading,spacing:12) {
                    selectionTitle
                        .font(.system(size:23,weight:.bold,design:.rounded)).tracking(-0.5).lineLimit(2).textSelection(.enabled)
                    selectionDescription
                        .font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if state.inputs.isEmpty {
                        HStack(spacing:9) {
                            Button { state.onChooseFiles?() } label:{Label("Choose files",systemImage:"plus").lineLimit(1).fixedSize()}
                                .buttonStyle(NarButtonStyle(.primary)).disabled(state.working)
                            Button { state.pasteContent() } label:{ LText("Paste").lineLimit(1).fixedSize() }.buttonStyle(NarButtonStyle(.secondary)).help("⌘V · Paste files, text, an image or link").disabled(state.working)
                            Button { state.onWebDownload?(WebLinkPayload.clipboardLink(),.video) } label:{Label("Download link",systemImage:"arrow.down.circle").lineLimit(1).fixedSize()}
                                .buttonStyle(NarButtonStyle(.secondary)).help(state.webShortcutAvailable ? "⌃⇧D · Download a copied link":"Download a copied link").disabled(state.working)
                        }.padding(.top,3)
                    } else {
                        HStack(spacing:9) {
                            actionMenuButton("Convert",.primary,disabled:formats.isEmpty) { HomeActionMenu.show(formats.map{format in (format=="gz" ? "GZIP":format.uppercased(),{state.select(.convert(format))})}) }
                            actionMenuButton("Tools",.secondary,disabled:tools.isEmpty) { HomeActionMenu.show(tools.map{tool in (tool.title,{state.select(.tool(tool))})}) }
                            actionMenuButton("File actions",.secondary,disabled:false) { HomeActionMenu.show(FileAction.allCases.map{action in (action.title,{state.perform(action)})}) }
                            Button { state.onOpenWheel?() } label:{Label("Open wheel",systemImage:"circle.hexagongrid").lineLimit(1).fixedSize()}
                                .buttonStyle(NarButtonStyle(.quiet)).disabled(state.working)
                        }.padding(.top,3)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if state.inputs.isEmpty { FileGarden(targeted:targeted,selected:false).frame(width:166,height:150).accessibilityHidden(true) }
            }
            if !state.inputs.isEmpty {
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
                    Button("Paste") {state.pasteContent()}.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(state.working)
                    Button("Clear") { state.inputs=[] }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(state.working)
                }
            } else {
                LText("Tip: drag files from Finder while holding \(chord(convertKey)) to convert, \(chord(toolsKey)) for tools, \(chord(actionsKey)) for file actions.")
                    .font(.system(size:11)).foregroundStyle(.secondary)
            }
        }.padding(24).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:26,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:26,style:.continuous).strokeBorder(targeted ? Color.nar:NarPalette.border,style:StrokeStyle(lineWidth:targeted ? 2:1,dash:targeted ? [7,5]:[])))
            .shadow(color:Color.nar.opacity(targeted ? 0.10:0),radius:20,y:6)
            .scaleEffect(targeted && NarMotion.enabled ? 1.008:1).narAnimation(value:targeted)
            .onDrop(of:WebLinkPayload.providerTypes,isTargeted:$targeted,perform:receiveDrop)
    }
    private func actionMenuButton(_ title:String,_ style:NarButtonKind,disabled:Bool,action:@escaping()->Void)->some View {
        Button(action:action) { HStack(spacing:6) { LText(title).lineLimit(1);Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)) }.fixedSize() }
            .buttonStyle(NarButtonStyle(style)).disabled(disabled || state.working)
    }
    private func chord(_ key:String)->String { ModifierChord.legacy(key)?.symbols ?? key }
    /// Copy goes through the catalog; file names and folders stay verbatim.
    @ViewBuilder private var selectionTitle:some View {
        if targeted { LText("Drop to add files") }
        else if state.inputs.isEmpty { LText("Add files") }
        else if state.inputs.count==1 { Text(verbatim:state.inputs[0].lastPathComponent) }
        else { LText("\(state.inputs.count) files selected") }
    }
    @ViewBuilder private var selectionDescription:some View {
        if state.inputs.isEmpty { LText("Choose files, paste them, or drag them here.") }
        else if state.inputs.count==1 { Text(verbatim:state.inputs[0].deletingLastPathComponent().abbreviatingWithTildeInPath) }
        else { LText("Choose what to do with them.") }
    }
    private var historySection:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Recent files").font(.system(size:16,weight:.bold,design:.rounded))
                NarPill(title:"\(state.history.count)")
                Spacer()
                HStack(spacing:6) { Image(systemName:"magnifyingglass").foregroundStyle(.secondary);TextField("Search",text:$historySearch).textFieldStyle(.plain).font(.system(size:11)) }
                    .padding(8).frame(width:185).background(NarPalette.inset,in:RoundedRectangle(cornerRadius:10))
            }
            VStack(spacing:3) {
                if recent.isEmpty { Text("No matches.").font(.callout).foregroundStyle(.secondary).padding(20).frame(maxWidth:.infinity) }
                ForEach(recent) { job in
                    RecentFileRow(job:job,canReuse:!state.working,onPreview:{state.preview(job)},onReuse:{ urls in
                        guard !state.working else { return }
                        state.inputs=urls
                    })
                }
            }.padding(7).narCard()
            if state.history.count>3 && historySearch.isEmpty {
                Button(allHistory ? "Show less":"Show all") { allHistory.toggle() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
        }.narAnimation(value:allHistory)
    }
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
@MainActor private enum HomeActionMenu {
    private final class Action:NSObject {
        let run:()->Void
        init(_ run:@escaping()->Void){self.run=run}
        @objc func invoke(){run()}
    }
    static func show(_ choices:[(String,()->Void)]) {
        let menu=NSMenu();let handlers=choices.map{Action($0.1)}
        for (index,choice) in choices.enumerated(){let item=NSMenuItem(title:choice.0,action:#selector(Action.invoke),keyEquivalent:"");item.target=handlers[index];menu.addItem(item)}
        withExtendedLifetime(handlers){menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)}
    }
}
