import SwiftUI
import AppKit
import NarCore

/// Info for folders: size, how many files and folders, kinds, dates and the largest files.
@MainActor final class FolderInfoModel:ObservableObject {
    @Published var info:FolderInfo?
    @Published var counting=""
    @Published var error:String?
    let urls:[URL]
    let token=CancellationToken()
    init(urls:[URL]) { self.urls=urls }
    func load() {
        let urls=urls,token=token
        Task {
            do {
                let result=try await Task.detached(priority:.userInitiated) { [self] in
                    try FolderInfo.scan(urls,token:token) { [self] _,label in Task { @MainActor in self.counting=label } }
                }.value
                info=result
            } catch { if !token.isCancelled { self.error=error.localizedDescription } }
        }
    }
}

struct FolderInfoView:View {
    let urls:[URL]
    @StateObject private var model:FolderInfoModel
    init(urls:[URL]) { self.urls=urls;_model=StateObject(wrappedValue:FolderInfoModel(urls:urls)) }
    private func size(_ bytes:Int64)->String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
    private func date(_ value:Date?)->String { value.map { $0.formatted(date:.abbreviated,time:.shortened) } ?? "—" }
    var body:some View {
        VStack(spacing:0) {
        ToolWindowHeader(symbol:"tag",title:urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) "+L10n.text("items"),subtitle:(urls[0].deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,verbatimTitle:true) { CopyPathButton(urls:urls) }
        Divider()
        ScrollView { VStack(alignment:.leading,spacing:18) {
            if let info=model.info {
                // One file, not a folder: its size, kind and dates say it all.
                let single=info.files == 1 && info.folders == 0 && urls.count == 1
                HStack(spacing:10) {
                    tile(size(info.bytes),"Size")
                    if single { tile(urls[0].pathExtension.isEmpty ? "—":urls[0].pathExtension.uppercased(),"Kind") }
                    else {
                        tile(info.files.formatted(),info.files == 1 ? "File":"Files")
                        tile(info.folders.formatted(),info.folders == 1 ? "Folder":"Folders")
                    }
                }
                GroupBox { VStack(spacing:9) {
                    row("On disk",size(info.diskBytes))
                    if !single {
                        row("Hidden items","\(info.hidden)")
                        if info.links>0 { row("Links","\(info.links)") }
                        row("Deepest level","\(info.deepest)")
                    }
                    Divider()
                    row("Created",date(info.created))
                    row("Modified",date(info.modified))
                    if !single { row("Last change inside",date(info.lastChangeInside)) }
                    if info.unreadable>0 { row("Could not read","\(info.unreadable)") }
                }.padding(6) }
                if !single,!info.kinds.isEmpty {
                    GroupBox { VStack(alignment:.leading,spacing:9) {
                        LText("Kinds").font(.headline)
                        ForEach(info.kinds,id:\.name) { kind in
                            VStack(alignment:.leading,spacing:4) {
                                HStack { LText(kind.name);Spacer();Text(verbatim:"\(kind.files) · \(size(kind.bytes))").foregroundStyle(.secondary).monospacedDigit() }.font(.system(size:12))
                                GeometryReader { geo in
                                    Capsule().fill(Color.nar.opacity(0.15)).overlay(alignment:.leading) {
                                        Capsule().fill(Color.nar).frame(width:geo.size.width*CGFloat(info.bytes>0 ? Double(kind.bytes)/Double(info.bytes):0))
                                    }
                                }.frame(height:5)
                            }
                        }
                    }.padding(6) }
                }
                if !single,!info.largest.isEmpty {
                    GroupBox { VStack(alignment:.leading,spacing:8) {
                        LText("Largest files").font(.headline)
                        ForEach(info.largest) { item in
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:item.path)]) } label:{
                                HStack { Text(verbatim:item.name).lineLimit(1).truncationMode(.middle);Spacer();Text(verbatim:size(item.bytes)).foregroundStyle(.secondary).monospacedDigit() }
                                    .font(.system(size:12)).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(L10n.text("Show in Finder"))
                        }
                    }.padding(6) }
                }
            } else if let error=model.error {
                Text(verbatim:error).foregroundStyle(.red)
            } else {
                HStack(spacing:10) { ProgressView().controlSize(.small);Text(verbatim:model.counting.isEmpty ? L10n.text("Counting…"):model.counting).foregroundStyle(.secondary) }
            }
        }.padding(22) }
        }
        .background(NarPalette.canvas).tint(.nar)
        .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false })
        .onAppear { model.load() }
        .onDisappear { model.token.cancel() }
    }
    private func tile(_ value:String,_ label:String)->some View {
        VStack(spacing:3) {
            Text(verbatim:value).font(.system(size:18,weight:.bold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            LText(label).font(.system(size:11)).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity).padding(.vertical,12)
            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
    }
    private func row(_ title:String,_ value:String)->some View {
        HStack { LText(title).foregroundStyle(.secondary);Spacer();Text(verbatim:value).monospacedDigit() }.font(.system(size:12))
    }
}

/// Copies the full paths, one per line. It is in both Metadata windows.
struct CopyPathButton:View {
    let urls:[URL]
    @State private var copied=false
    var body:some View {
        Button {
            NSPasteboard.general.clearContents()
            copied=NSPasteboard.general.setString(urls.map(\.path).joined(separator:"\n"),forType:.string)
            Task { try? await Task.sleep(nanoseconds:1_500_000_000);copied=false }
        } label:{ Label { LText(copied ? "Copied":"Copy Path") } icon:{ Image(systemName:copied ? "checkmark":"link") } }
        .buttonStyle(NarButtonStyle(.secondary,compact:true)).fixedSize().accessibilityIdentifier("metadata.copyPath")
    }
}
