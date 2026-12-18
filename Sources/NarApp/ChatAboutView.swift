import SwiftUI
import AppKit
import NarCore

struct ChatAboutView:View {
    @StateObject var model:ChatAboutModel
    @ObservedObject private var store=AIConnectionStore.shared
    @FocusState private var composerFocused:Bool
    @State private var dropping=false
    var body:some View {
        VStack(spacing:0) {
            header
            Divider().opacity(0.5)
            if store.isReady { conversation;composer } else { setup }
        }
        .background(NarPalette.canvas)
        .buttonStyle(NarButtonStyle())
        .overlay { if dropping { dropOverlay } }
        .onDrop(of:[.fileURL],isTargeted:store.isReady ? $dropping:.constant(false)) { providers in
            guard store.isReady else { return false }
            for provider in providers {
                _=provider.loadObject(ofClass:URL.self) { url,_ in
                    if let url { Task { @MainActor in model.attach([url]) } }
                }
            }
            composerFocused=true
            return true
        }
        .background(PasteCatcher(enabled:store.isReady) { model.paste() })
        .task(id:store.activeConnection()?.model.id) { await model.prepare() }
        .onChange(of:modes) { _ in if model.mode != shownMode { model.mode=shownMode } }
        .onAppear {
            composerFocused=true
            if model.mode != shownMode { model.mode=shownMode }
            // A model saved before Nar knew about thinking gets its details once.
            if let kind=store.activeKind,store.activeConnection()?.model.thinking == nil,!store.loading.contains(kind) { Task { await store.refresh(kind) } }
        }
    }

    private var header:some View {
        HStack(spacing:12) {
            WindowCloseButton().frame(width:34,height:34)
            FileIcon(url:model.inputs.count == 1 ? model.inputs[0]:nil,size:36)
            VStack(alignment:.leading,spacing:2) {
                Text(model.title).font(.system(size:15,weight:.bold,design:.rounded)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:6) {
                    if model.reading { ProgressView().controlSize(.mini);LText("Reading…") }
                    else { Text(subtitle) }
                    if !model.reading,let context=model.context,!(context.notes.isEmpty && !context.truncated) {
                        // What Nar left out, on hover only.
                        let notes=Array(Set(context.notes)).sorted()+(context.truncated ? ["Some content was too long, so Nar sent only its first part."]:[])
                        Image(systemName:"info.circle").help(notes.map(L10n.text).joined(separator:"\n")).accessibilityLabel(notes.map(L10n.text).joined(separator:" "))
                    }
                }
                .font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength:8)
            if store.isReady,modes.count>1 {
                Picker(L10n.text("Mode"),selection:Binding(get:{ shownMode },set:{ model.mode=$0 })) {
                    ForEach(modes) { LText($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                .help(L10n.text("Quick, Normal and Deep set how long the AI thinks. Web Search and Deep Search also search the web."))
            }
            if model.started {
                Button { model.reset();composerFocused=true } label:{ Image(systemName:"square.and.pencil").font(.system(size:15,weight:.medium)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("New Chat")).accessibilityLabel(L10n.text("New Chat"))
            }
        }
        .padding(.horizontal,20).padding(.vertical,17).frame(minHeight:82)
        .background(WindowDragRegion())
    }
    private var modes:[ChatMode] { ChatMode.available(thinking:store.activeConnection()?.model.supportsThinking == true,search:store.canSearch) }
    /// A choice the model in use cannot do becomes the nearest one it can.
    private var shownMode:ChatMode {
        if modes.contains(model.mode) { return model.mode }
        if model.mode == .deepSearch { return modes.contains(.deep) ? .deep:(modes.contains(.webSearch) ? .webSearch:.normal) }
        return .normal
    }

    /// Kind and size of the chosen item, so the user sees what the AI reads.
    private var subtitle:String {
        guard model.inputs.count == 1 else { return L10n.text("\(model.inputs.count) items") }
        let url=model.inputs[0]
        let values=try? url.resourceValues(forKeys:[.localizedTypeDescriptionKey,.fileSizeKey])
        if AIFileContextBuilder.isFolder(url) {
            let count=(try? FileManager.default.contentsOfDirectory(atPath:url.path).filter { !$0.hasPrefix(".") }.count) ?? 0
            return L10n.text("Folder")+" · "+L10n.text("\(count) items")
        }
        var parts=[values?.localizedTypeDescription ?? url.pathExtension.uppercased()]
        if let size=values?.fileSize { parts.append(ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file)) }
        return parts.joined(separator:" · ")
    }

    private var setup:some View {
        VStack(spacing:14) {
            Spacer()
            Image(systemName:"bubble.left.and.text.bubble.right").font(.system(size:40)).foregroundStyle(Color.nar)
            LText("Connect an AI service").font(.system(size:17,weight:.bold,design:.rounded))
            LText("Nar sends the text and pictures it read from your files to the service you choose.").font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center)
            Button("Open AI Settings") { model.openSettings() }.buttonStyle(NarButtonStyle(.primary))
            Spacer()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(24)
    }

    private var conversation:some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:24) {
                    ForEach(model.entries) { entry in
                        EntryView(entry:entry,model:model,isLast:entry.id == model.entries.last?.id).id(entry.id)
                            .transition(NarMotion.enabled ? .opacity.combined(with:.move(edge:.bottom)):.identity)
                    }
                    Color.clear.frame(height:1).id("end")
                }
                .frame(maxWidth:720).frame(maxWidth:.infinity)
                .padding(.horizontal,24).padding(.vertical,22)
            }
            .onChange(of:model.entries.last?.raw) { _ in proxy.scrollTo("end",anchor:.bottom) }
            .onChange(of:model.entries.count) { _ in withAnimation(.easeOut(duration:0.2)) { proxy.scrollTo("end",anchor:.bottom) } }
        }
    }

    private var composer:some View {
        VStack(alignment:.leading,spacing:8) {
            if !model.pending.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) { ForEach(model.pending,id:\.self) { url in AttachmentChip(url:url) { model.detach(url) } } }
                }
            }
            HStack(alignment:.bottom,spacing:6) {
                Button { model.chooseAttachments() } label:{ Image(systemName:"paperclip").font(.system(size:16,weight:.medium)).frame(width:28,height:30) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("Add Files")).accessibilityLabel(L10n.text("Add Files"))
                TextField(L10n.text(model.webSearch ? "Ask or search the web…":"Ask anything…"),text:$model.draft,axis:.vertical)
                    .textFieldStyle(.plain).font(.system(size:15)).lineLimit(1...8).focused($composerFocused)
                    .onSubmit { model.send() }
                    .padding(.vertical,6)
                if model.streaming {
                    Button { model.stop() } label:{ Image(systemName:"stop.circle.fill").font(.system(size:28)) }.buttonStyle(.plain).foregroundStyle(Color.nar)
                        .keyboardShortcut(.cancelAction).help(L10n.text("Stop")).accessibilityLabel(L10n.text("Stop"))
                } else {
                    Button { model.send() } label:{ Image(systemName:"arrow.up.circle.fill").font(.system(size:28)) }.buttonStyle(.plain).foregroundStyle(model.canSend ? Color.nar:Color.secondary.opacity(0.4))
                        .disabled(!model.canSend).help(L10n.text("Send")).accessibilityLabel(L10n.text("Send"))
                }
            }
        }
        .padding(.leading,8).padding(.trailing,8).padding(.vertical,8)
        .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:18,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(composerFocused ? Color.nar.opacity(0.45):NarPalette.border,lineWidth:1))
        .shadow(color:.black.opacity(0.05),radius:10,y:3)
        .frame(maxWidth:720).frame(maxWidth:.infinity)
        .padding(.horizontal,24).padding(.bottom,18).padding(.top,6)
    }

    private var dropOverlay:some View {
        ZStack {
            NarPalette.canvas.opacity(0.88)
            RoundedRectangle(cornerRadius:20,style:.continuous).strokeBorder(Color.nar,style:StrokeStyle(lineWidth:2,dash:[8,6])).padding(14)
            VStack(spacing:10) {
                Image(systemName:"plus.circle.fill").font(.system(size:34)).foregroundStyle(Color.nar)
                LText("Add to the chat").font(.system(size:16,weight:.semibold,design:.rounded))
            }
        }.allowsHitTesting(false)
    }
}

/// Catches ⌘V in the chat window so a copied screenshot or file goes into the chat.
/// The handler returns false for text; then the message field pastes as usual.
private struct PasteCatcher:NSViewRepresentable {
    let enabled:Bool
    let onPaste:()->Bool
    func makeNSView(context:Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view:MonitorView,context:Context) { view.enabled=enabled;view.onPaste=onPaste }
    final class MonitorView:NSView {
        var enabled=false
        var onPaste:(()->Bool)?
        private var monitor:Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor);self.monitor=nil }
            guard window != nil else { return }
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self,self.enabled,let window=self.window,event.window === window,window.attachedSheet == nil,
                      event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
                return self.onPaste?() == true ? nil:event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// The Finder icon of a file, or a stack for several items.
private struct FileIcon:View {
    let url:URL?
    let size:CGFloat
    var body:some View {
        if let url {
            Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().interpolation(.high).frame(width:size,height:size)
        } else {
            Image(systemName:"square.stack.3d.up").font(.system(size:size*0.46,weight:.semibold)).foregroundStyle(Color.nar)
                .frame(width:size,height:size).background(Color.nar.opacity(0.10),in:RoundedRectangle(cornerRadius:size*0.28))
        }
    }
}

/// A file added to the chat: icon and name, with a remove button while it waits in the composer.
private struct AttachmentChip:View {
    let url:URL
    var remove:(()->Void)?=nil
    var body:some View {
        HStack(spacing:6) {
            FileIcon(url:url,size:18)
            Text(url.lastPathComponent).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle).frame(maxWidth:180,alignment:.leading)
            if let remove {
                Button(action:remove) { Image(systemName:"xmark.circle.fill").font(.system(size:12)) }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L10n.text("Remove")).accessibilityLabel(L10n.text("Remove"))
            }
        }
        .padding(.leading,6).padding(.trailing,remove == nil ? 10:6).padding(.vertical,5)
        .background(NarPalette.inset,in:Capsule())
        .help(url.path)
    }
}

private struct EntryView:View {
    let entry:ChatAboutModel.Entry
    @ObservedObject var model:ChatAboutModel
    let isLast:Bool
    @State private var hovering=false
    @State private var copied=false
    @State private var showsSources=false
    var body:some View {
        if entry.role == .user {
            VStack(alignment:.trailing,spacing:6) {
                if !entry.attachments.isEmpty {
                    HStack(spacing:6) { Spacer(minLength:80);ForEach(entry.attachments,id:\.self) { AttachmentChip(url:$0) } }
                }
                HStack {
                    Spacer(minLength:80)
                    Text(entry.shown).font(.system(size:15)).lineSpacing(3).textSelection(.enabled)
                        .padding(.horizontal,15).padding(.vertical,10)
                        .background(Color.nar.opacity(0.14),in:RoundedRectangle(cornerRadius:18,style:.continuous))
                }
            }.frame(maxWidth:.infinity,alignment:.trailing)
        } else {
            HStack(alignment:.top,spacing:12) {
                Image(systemName:"sparkle").font(.system(size:12,weight:.bold)).foregroundStyle(Color.nar)
                    .frame(width:26,height:26).background(Color.nar.opacity(0.12),in:Circle()).padding(.top,1)
                VStack(alignment:.leading,spacing:10) {
                    if entry.raw.isEmpty,!entry.finished,!entry.searching {
                        TypingDots().padding(.top,8)
                    } else if !entry.shown.isEmpty {
                        MarkdownBlocks(text:entry.shown)
                            .contextMenu { Button(L10n.text("Copy")) { copy() } }
                    }
                    if entry.searching,!entry.finished {
                        HStack(spacing:8) { ProgressView().controlSize(.small);LText("Searching the web…") }
                            .font(.system(size:13,weight:.medium)).foregroundStyle(.secondary).padding(.top,entry.raw.isEmpty ? 4:0)
                    }
                    if let notice=entry.notice {
                        Label { Text(notice).textSelection(.enabled) } icon:{ Image(systemName:"globe") }.font(.system(size:12)).foregroundStyle(.secondary)
                    }
                    if let failure=entry.failure {
                        Label { Text(failure).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.system(size:13)).foregroundStyle(.red)
                    }
                    if entry.finished,!entry.actions.isEmpty {
                        VStack(alignment:.leading,spacing:6) { ForEach(entry.actions) { action in actionButton(action) } }
                    }
                    if entry.finished,!entry.greeting { toolbar }
                }
                Spacer(minLength:24)
            }
            .contentShape(Rectangle())
            .onHover { hovering=$0 }
        }
    }
    /// The web pages the answer used, listed when the user clicks Sources.
    private var sourceList:some View {
        VStack(alignment:.leading,spacing:2) {
            ForEach(entry.sources.prefix(10)) { source in
                Link(destination:source.url) {
                    HStack(alignment:.top,spacing:9) {
                        Image(systemName:"globe").font(.system(size:12)).foregroundStyle(Color.nar).padding(.top,2)
                        VStack(alignment:.leading,spacing:2) {
                            Text(source.title).font(.system(size:13,weight:.medium)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                            Text(source.site).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength:0)
                    }
                    .padding(.horizontal,10).padding(.vertical,7).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(source.url.absoluteString)
            }
        }
        .padding(6).frame(width:320)
    }
    /// Sources, Copy and Try Again, quiet until the pointer is over the answer (always shown on the last one).
    private var toolbar:some View {
        HStack(spacing:14) {
            if !entry.sources.isEmpty {
                Button { showsSources.toggle() } label:{ Label(L10n.text("Sources")+" · \(min(entry.sources.count,10))",systemImage:"globe") }
                    .popover(isPresented:$showsSources,arrowEdge:.bottom) { sourceList }
            }
            if !entry.shown.isEmpty {
                Button { copy() } label:{ Label(L10n.text(copied ? "Copied":"Copy"),systemImage:copied ? "checkmark":"doc.on.doc") }
            }
            if isLast,model.canRetry {
                Button { model.retry() } label:{ Label(L10n.text("Try Again"),systemImage:"arrow.clockwise") }
            }
        }
        .buttonStyle(.plain).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
        .opacity(hovering || isLast ? 1:0).animation(.easeOut(duration:0.12),value:hovering)
    }
    private func copy() {
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(entry.shown,forType:.string)
        copied=true
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { copied=false }
    }
    /// A button until the action ran; then a result line, with Undo when the action changed files.
    @ViewBuilder private func actionButton(_ action:AIActionSuggestion) -> some View {
        let label=model.label(action)
        let result=entry.results[action.id]
        HStack(spacing:10) {
            switch result {
            case .done(let text)?:
                Label { Text(text).lineLimit(2) } icon:{ Image(systemName:"checkmark.circle.fill").foregroundStyle(NarPalette.forest) }
                    .font(.system(size:13,weight:.medium))
                if model.canUndo(action,in:entry.id) {
                    Button(L10n.text("Undo")) { model.undo(action,in:entry.id) }.buttonStyle(.plain).font(.system(size:13,weight:.semibold)).foregroundStyle(Color.nar)
                }
            case .failed(let text)?:
                Button { model.run(action,in:entry.id) } label:{ Label { Text(L10n.text(label.title)).lineLimit(2) } icon:{ Image(systemName:label.symbol) } }
                    .buttonStyle(NarButtonStyle(.primary,compact:true))
                if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.red) }
            case nil:
                Button { model.run(action,in:entry.id) } label:{ Label { Text(L10n.text(label.title)).lineLimit(2) } icon:{ Image(systemName:label.symbol) } }
                    .buttonStyle(NarButtonStyle(action.kind == .trash ? .secondary:.primary,compact:true))
            }
        }
    }
}

/// Three dots that pulse while the answer has not started.
private struct TypingDots:View {
    @State private var phase=false
    var body:some View {
        HStack(spacing:5) {
            ForEach(0..<3) { index in
                Circle().fill(Color.secondary).frame(width:6,height:6)
                    .opacity(phase ? 1:0.3)
                    .animation(NarMotion.enabled ? .easeInOut(duration:0.6).repeatForever().delay(Double(index)*0.2):nil,value:phase)
            }
        }.onAppear { phase=true }.accessibilityLabel(L10n.text("Thinking"))
    }
}

/// Renders the Markdown that models write: paragraphs, headings, lists and code blocks.
struct MarkdownBlocks:View {
    enum Block:Hashable { case paragraph(String),heading(String,Int),bullet(String,Int),numbered(String,String,Int),code(String) }
    let text:String
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            ForEach(Array(Self.blocks(text).enumerated()),id:\.offset) { _,block in view(block) }
        }
        .font(.system(size:15)).lineSpacing(4).textSelection(.enabled)
        .fixedSize(horizontal:false,vertical:true)
    }
    @ViewBuilder private func view(_ block:Block) -> some View {
        switch block {
        case .paragraph(let text):Text(Self.inline(text))
        case .heading(let text,let level):Text(Self.inline(text)).font(.system(size:level == 1 ? 18:16,weight:.bold,design:.rounded)).padding(.top,4)
        case .bullet(let text,let indent):
            HStack(alignment:.firstTextBaseline,spacing:8) { Text("•").foregroundStyle(Color.nar);Text(Self.inline(text)) }.padding(.leading,CGFloat(indent)*16)
        case .numbered(let number,let text,let indent):
            HStack(alignment:.firstTextBaseline,spacing:6) { Text(number).foregroundStyle(.secondary).monospacedDigit();Text(Self.inline(text)) }.padding(.leading,CGFloat(indent)*16)
        case .code(let code):
            Text(code).font(.system(size:13,design:.monospaced)).lineSpacing(2)
                .padding(12).padding(.trailing,24).frame(maxWidth:.infinity,alignment:.leading)
                .background(NarPalette.inset,in:RoundedRectangle(cornerRadius:10,style:.continuous))
                .overlay(alignment:.topTrailing) {
                    Button { NSPasteboard.general.clearContents();NSPasteboard.general.setString(code,forType:.string) } label:{ Image(systemName:"doc.on.doc").font(.system(size:11)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(8).help(L10n.text("Copy")).accessibilityLabel(L10n.text("Copy"))
                }
        }
    }
    static func inline(_ text:String) -> AttributedString {
        (try? AttributedString(markdown:text,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
    static func blocks(_ text:String) -> [Block] {
        var blocks:[Block]=[],paragraph:[String]=[],code:[String]?=nil
        func flush() { if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator:"\n")));paragraph=[] } }
        for line in text.components(separatedBy:"\n") {
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines=code { blocks.append(.code(lines.joined(separator:"\n")));code=nil } else { flush();code=[] }
                continue
            }
            if code != nil { code!.append(line);continue }
            let indent=(line.prefix { $0 == " " }.count)/2
            if trimmed.isEmpty { flush();continue }
            if let match=trimmed.range(of:#"^#{1,4} "#,options:.regularExpression) {
                flush();blocks.append(.heading(String(trimmed[match.upperBound...]),trimmed[match].count-1));continue
            }
            if let match=trimmed.range(of:#"^[-*•] "#,options:.regularExpression) {
                flush();blocks.append(.bullet(String(trimmed[match.upperBound...]),indent));continue
            }
            if let match=trimmed.range(of:#"^\d{1,3}[.)] "#,options:.regularExpression) {
                flush();blocks.append(.numbered(String(trimmed[match].dropLast()),String(trimmed[match.upperBound...]),indent));continue
            }
            paragraph.append(trimmed)
        }
        if let lines=code { blocks.append(.code(lines.joined(separator:"\n"))) }
        flush()
        return blocks
    }
}
