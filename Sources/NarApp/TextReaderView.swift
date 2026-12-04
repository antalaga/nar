import SwiftUI
import AppKit
import NarCore

/// Resumes a continuation once: whichever of the waiting tasks finishes first wins.
final class ResumeOnce:@unchecked Sendable {
    private let lock=NSLock()
    private var continuation:CheckedContinuation<TextReadReport?,Never>?
    init(_ continuation:CheckedContinuation<TextReadReport?,Never>) { self.continuation=continuation }
    func resume(_ value:TextReadReport?) {
        lock.lock();let waiting=continuation;continuation=nil;lock.unlock()
        waiting?.resume(returning:value)
    }
}

@MainActor final class TextReaderModel:ObservableObject {
    @Published var report=TextReadReport()
    @Published var busy=false
    @Published var label=""
    @Published var password=""
    @Published var needsPassword=false
    @Published var error:String?
    /// The text the person may tidy before copying or saving.
    @Published var text=""
    @Published var page=0
    @Published var copiedAll=false
    @Published var copiedLine:UUID?
    @Published var copiedFinding:UUID?
    /// True while the accurate read runs after the quick one is on screen.
    @Published var refining=false
    @Published var layout:TextLayout = .page { didSet { if oldValue != layout { relayout() } } }
    @Published var search=""
    @Published var zoom:CGFloat=1
    /// The text as Nar made it. When the shown text still matches, a better read or a new layout may replace it.
    var generated=""
    let inputs:[URL]
    let onSuccess:(SuccessNotice)->Void
    var token=CancellationToken()
    init(inputs:[URL],onSuccess:@escaping(SuccessNotice)->Void) { self.inputs=inputs;self.onSuccess=onSuccess }

    /// Reads with the accurate reader and shows its result directly. Only when it is slow (its first run
    /// after Nar is updated) does the quick result show meanwhile, to be replaced when the accurate one is ready.
    func read() {
        guard !busy else { return }
        busy=true;refining=false;error=nil;needsPassword=false;copiedAll=false;page=0;token=CancellationToken()
        let source=inputs,password=password.isEmpty ? nil:password,cancel=token,model=self
        let accurate=Task.detached(priority:.userInitiated) {
            try TextReaderEngine.read(source,password:password,accurate:true,token:cancel) { _,message in Task { @MainActor in model.label=message } }
        }
        Task {
            if let result=await Self.first(accurate,within:3) { present(result,cancel:cancel);busy=false;return }
            do {
                let quick=try await Task.detached(priority:.userInitiated) { try TextReaderEngine.read(source,password:password,accurate:false,token:cancel) }.value
                try cancel.check()
                if quick.foundNothing,quick.errors.isEmpty {
                    // The quick reader misses small, slanted or handwritten text. Do not report "nothing"
                    // while the careful reader is still working: wait for it, but not forever.
                    label=L10n.text("Reading more carefully…")
                    if let better=await Self.first(accurate,within:90) { present(better,cancel:cancel);busy=false;return }
                    present(quick,cancel:cancel);busy=false
                    if !cancel.isCancelled { self.error=L10n.text("No text was found yet. macOS may still be preparing text recognition. Try again in a minute.") }
                    return
                }
                present(quick,cancel:cancel);busy=false
                guard !needsPassword,!quick.foundNothing else { return }
                refining=true
                let better=try await accurate.value
                guard !cancel.isCancelled,token === cancel else { return }
                let untouched=text == generated,pageIndex=page
                report=better
                if untouched { generated=better.text(layout);text=generated }
                page=min(pageIndex,max(0,better.pages.count-1))
                refining=false
            } catch { if !cancel.isCancelled { self.error=error.localizedDescription };busy=false;refining=false }
        }
    }
    func present(_ result:TextReadReport,cancel:CancellationToken) {
        guard !cancel.isCancelled else { return }
        report=result;generated=result.text(layout);text=generated
        needsPassword=result.errors.contains { $0.hasSuffix("This PDF needs its password.") }
    }
    /// The task's result if it finishes within the time, otherwise nil. The task keeps running.
    static func first(_ task:Task<TextReadReport,Error>,within seconds:Double) async -> TextReadReport? {
        await withCheckedContinuation { (continuation:CheckedContinuation<TextReadReport?,Never>) in
            let once=ResumeOnce(continuation)
            Task { once.resume(try? await task.value) }
            Task { try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000));once.resume(nil) }
        }
    }
    func relayout() {
        guard text == generated else { generated=report.text(layout);return }
        generated=report.text(layout);text=generated
    }
    func matches(_ line:TextLine)->Bool { !search.isEmpty && line.text.localizedCaseInsensitiveContains(search) }
    var matchCount:Int { search.isEmpty ? 0:report.pages.reduce(0) { $0+$1.lines.filter(matches).count } }
    /// Shows the first page with a match when the current page has none.
    func showFirstMatch() {
        guard !search.isEmpty,report.pages.indices.contains(page),!report.pages[page].lines.contains(where:matches),
              let first=report.pages.firstIndex(where:{ $0.lines.contains(where:matches) }) else { return }
        page=first
    }
    func copyPage() {
        guard report.pages.indices.contains(page),copy(report.pages[page].text(layout)) else { return }
        onSuccess(SuccessNotice(title:"Page copied.",detail:"Ready to paste."))
    }
    func copy(_ string:String)->Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(string,forType:.string)
    }
    func copyAll() {
        guard copy(text) else { error="Could not copy the text.";return }
        copiedAll=true
        onSuccess(SuccessNotice(title:"Text copied.",detail:"Ready to paste."))
    }
    func copyLine(_ line:TextLine) {
        guard copy(line.text) else { return }
        copiedLine=line.id
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);if copiedLine == line.id { copiedLine=nil } }
    }
    func copyFinding(_ finding:TextFinding) {
        guard copy(finding.value) else { return }
        copiedFinding=finding.id
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);if copiedFinding == finding.id { copiedFinding=nil } }
    }
    func saveText() {
        let panel=NSSavePanel()
        panel.nameFieldStringValue=(inputs.count == 1 ? inputs[0].deletingPathExtension().lastPathComponent:"Text")+".txt"
        panel.allowedContentTypes=[.plainText]
        if let folder=inputs.first?.deletingLastPathComponent() { panel.directoryURL=folder }
        guard panel.runModal() == .OK,let url=panel.url else { return }
        do { try text.write(to:url,atomically:true,encoding:.utf8);onSuccess(.action("Text saved.",files:[url])) } catch { self.error=error.localizedDescription }
    }
}

struct TextReaderView:View {
    @StateObject private var model:TextReaderModel
    @MainActor init(inputs:[URL],onSuccess:@escaping(SuccessNotice)->Void) { _model=StateObject(wrappedValue:TextReaderModel(inputs:inputs,onSuccess:onSuccess)) }
    var pages:[TextPage] { model.report.pages }
    var current:TextPage? { pages.indices.contains(model.page) ? pages[model.page]:nil }
    var body:some View {
        VStack(spacing:0) {
            header
            Divider()
            Group {
                if model.busy { reading }
                else if model.needsPassword && model.report.pages.isEmpty { passwordPrompt }
                else if model.report.foundNothing { emptyState }
                else { results }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            footer
        }.frame(minWidth:820,minHeight:520).background(NarPalette.canvas).tint(.nar)
            .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false })
            .narAnimation(value:model.busy).onAppear { model.read() }.onDisappear { model.token.cancel() }
    }
    var header:some View {
        HStack(spacing:14) {
            WindowCloseButton().frame(width:34,height:34)
            ZStack {
                WindowDragRegion()
                HStack(spacing:13) {
                    Image(systemName:"text.viewfinder").font(.system(size:19,weight:.medium)).foregroundStyle(Color.nar).frame(width:44,height:44).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:14))
                    VStack(alignment:.leading,spacing:5) { LText("Read Text").font(.system(size:21,weight:.bold,design:.rounded)).tracking(-0.5);LText("Copy the words, links and codes in this file.").font(.system(size:11)).foregroundStyle(.secondary) }
                    Spacer()
                    NarPill(title:model.inputs.count>1 ? "\(model.inputs.count) files":model.inputs.first?.pathExtension.uppercased() ?? "FILE",symbol:"doc")
                }.allowsHitTesting(false)
            }
        }.padding(.horizontal,20).padding(.vertical,17).frame(height:82)
    }
    var reading:some View {
        VStack(spacing:12) {
            ProgressView().controlSize(.regular)
            LText("Reading…").font(.system(size:14,weight:.semibold,design:.rounded))
            Text(verbatim:model.label).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Button("Cancel") { model.token.cancel() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
        }.padding(40)
    }
    var passwordPrompt:some View {
        VStack(spacing:14) {
            Image(systemName:"lock.doc").font(.system(size:38,weight:.light)).foregroundStyle(NarPalette.forest)
            LText("This PDF is locked.").font(.system(size:19,weight:.bold,design:.rounded))
            HStack { SecureField("Password",text:$model.password).textFieldStyle(.roundedBorder).frame(width:220).onSubmit { model.read() };Button("Unlock") { model.read() }.buttonStyle(NarButtonStyle(.primary,compact:true)).disabled(model.password.isEmpty) }
        }.padding(40)
    }
    var emptyState:some View {
        VStack(spacing:12) {
            Image(systemName:"text.viewfinder").font(.system(size:42,weight:.light)).foregroundStyle(NarPalette.forest)
            LText("No text or codes here.").font(.system(size:19,weight:.bold,design:.rounded))
            LText("Try a sharper photo, taken straight on with good light.").font(.system(size:12)).foregroundStyle(.secondary)
            if let error=model.error { LText(error).font(.caption).foregroundStyle(.orange) }
        }.padding(40)
    }
    var results:some View {
        HStack(spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:10) {
                    if pages.count>1 {
                        Button { model.page=max(0,model.page-1) } label:{ Image(systemName:"chevron.left").frame(width:22,height:22) }.disabled(model.page == 0).help(L10n.text("Previous page"))
                        Text(verbatim:current.map { page in
                            let files=Set(pages.map(\.sourceName)).count
                            return (files>1 ? page.sourceName+" · ":"")+L10n.text("Page \(model.page+1) of \(pages.count)")
                        } ?? "").font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        Button { model.page=min(pages.count-1,model.page+1) } label:{ Image(systemName:"chevron.right").frame(width:22,height:22) }.disabled(model.page >= pages.count-1).help(L10n.text("Next page"))
                    } else if let current { Text(verbatim:current.sourceName).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle) }
                    Spacer()
                    LText(model.copiedLine == nil ? "Click a line to copy it.":"Line copied.").font(.system(size:11)).foregroundStyle(model.copiedLine == nil ? Color.secondary:NarPalette.goldInk)
                }.buttonStyle(.plain).padding(.horizontal,20).padding(.vertical,12)
                if let current {
                    PageWithLines(page:current,copiedLine:model.copiedLine,zoom:$model.zoom,matches:model.matches) { model.copyLine($0) }
                        .overlay(alignment:.bottomTrailing) {
                            ZoomControl(zoom:$model.zoom).padding(.vertical,2).background(.regularMaterial,in:Capsule()).environment(\.colorScheme,.dark).padding(12)
                        }
                        .padding([.horizontal,.bottom],16)
                }
            }.frame(minWidth:400,maxWidth:.infinity,maxHeight:.infinity).background(NarPalette.inset.opacity(0.55))
            Divider()
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find in text",text:$model.search).textFieldStyle(.plain).onChange(of:model.search) { _ in model.showFirstMatch() }
                    if !model.search.isEmpty {
                        LText(model.matchCount == 1 ? "1 line":"\(model.matchCount) lines").font(.system(size:11).monospacedDigit()).foregroundStyle(model.matchCount == 0 ? Color.secondary:NarPalette.goldInk)
                        Button { model.search="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Clear search"))
                    }
                }.padding(.horizontal,10).padding(.vertical,8).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:10,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:10,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
                if !model.report.findings.isEmpty {
                    PanelSection(title:"Found",trailing:"\(model.report.findings.count)") {
                        ScrollView { VStack(spacing:6) { ForEach(model.report.findings) { finding in findingRow(finding) } } }.frame(maxHeight:170).fixedSize(horizontal:false,vertical:true)
                    }
                }
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text(verbatim:L10n.uppercase("Text")).font(.system(size:10,weight:.bold,design:.rounded)).tracking(0.9).foregroundStyle(.secondary)
                        if model.refining { ProgressView().controlSize(.mini);LText("Improving…").font(.system(size:11)).foregroundStyle(.secondary) }
                        else { LText(wordCount).font(.system(size:11)).foregroundStyle(.secondary) }
                        Spacer()
                        Picker("Layout",selection:$model.layout) { LText("Rows").tag(TextLayout.page);LText("Paragraphs").tag(TextLayout.paragraphs) }.pickerStyle(.segmented).labelsHidden().frame(width:170)
                            .help(L10n.text("Rows keep the lines as on the page. Paragraphs join them into running text."))
                    }
                    if model.text.isEmpty { LText("No words in this file. Only codes.").font(.system(size:12)).foregroundStyle(.secondary) }
                    else {
                        TextEditor(text:$model.text).font(.system(size:14)).lineSpacing(4).scrollContentBackground(.hidden).padding(10)
                            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
                    }
                }.frame(maxHeight:.infinity,alignment:.top)
                ForEach(model.report.errors,id:\.self) { Text(verbatim:$0).font(.caption).foregroundStyle(.orange) }
                if let error=model.error { LText(error).font(.caption).foregroundStyle(.orange) }
            }.padding(20).frame(width:440).frame(maxHeight:.infinity,alignment:.top)
        }
    }
    var wordCount:String {
        let words=model.text.split { $0.isWhitespace || $0.isNewline }.count
        return words == 1 ? "1 word":"\(words) words"
    }
    func findingRow(_ finding:TextFinding)->some View {
        let symbol=["code":"qrcode","link":"link","email":"envelope","phone":"phone"][finding.kind.rawValue] ?? "doc"
        return HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:13)).foregroundStyle(NarPalette.goldInk).frame(width:20)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:finding.value).font(.system(size:12,weight:.medium)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let detail=finding.detail { Text(verbatim:detail).font(.system(size:10)).foregroundStyle(.secondary) }
            }
            Spacer(minLength:4)
            if let url=finding.url { Button { NSWorkspace.shared.open(url) } label:{ LText("Open") }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
            Button { model.copyFinding(finding) } label:{ Image(systemName:model.copiedFinding == finding.id ? "checkmark":"doc.on.doc") }.buttonStyle(NarButtonStyle(.secondary,compact:true)).help(L10n.text("Copy")).accessibilityLabel(L10n.text("Copy"))
        }.padding(.horizontal,10).padding(.vertical,8).narCard(radius:10)
    }
    var footer:some View {
        HStack(spacing:10) {
            Button { model.read() } label:{ Label("Read again",systemImage:"arrow.clockwise") }.buttonStyle(NarButtonStyle(.quiet)).disabled(model.busy)
            Spacer()
            if pages.count>1 { Button { model.copyPage() } label:{ LText("Copy Page") }.buttonStyle(NarButtonStyle(.secondary)).disabled(model.busy) }
            Button { model.saveText() } label:{ LText("Save as Text…") }.buttonStyle(NarButtonStyle(.secondary)).disabled(model.busy || model.text.isEmpty)
            Button { model.copyAll() } label:{ LText(model.copiedAll ? "Copied":"Copy Text") }.buttonStyle(NarButtonStyle(.primary)).disabled(model.busy || model.text.isEmpty).keyboardShortcut("c",modifiers:[.command,.shift])
        }.padding(.horizontal,20).padding(.vertical,14)
    }
}

/// The page with a soft box over each line Nar read. A click copies that line.
/// Lines that match the search stand out. Zoom with the buttons or a pinch, then scroll.
private struct PageWithLines:View {
    let page:TextPage
    let copiedLine:UUID?
    @Binding var zoom:CGFloat
    let matches:(TextLine)->Bool
    let onCopy:(TextLine)->Void
    @State private var hovered:UUID?
    @State private var pinchStart:CGFloat?
    var body:some View {
        GeometryReader { geo in
            let w=CGFloat(page.image.width),h=CGFloat(page.image.height)
            let fit=min(geo.size.width/max(1,w),geo.size.height/max(1,h))
            let size=CGSize(width:w*fit*zoom,height:h*fit*zoom)
            ScrollView([.horizontal,.vertical],showsIndicators:zoom>1) {
                ZStack(alignment:.topLeading) {
                    Image(decorative:page.image,scale:1).resizable().interpolation(.high).frame(width:size.width,height:size.height)
                    ForEach(page.lines) { line in
                        let r=CGRect(x:line.box.minX*size.width,y:line.box.minY*size.height,width:line.box.width*size.width,height:line.box.height*size.height).insetBy(dx:-3,dy:-2)
                        let found=matches(line),active=hovered == line.id || copiedLine == line.id
                        RoundedRectangle(cornerRadius:3).fill((found ? Color.yellow:Color.nar).opacity(copiedLine == line.id ? 0.4:found ? 0.45:active ? 0.22:0.06))
                            .overlay(RoundedRectangle(cornerRadius:3).strokeBorder((found ? Color.orange:Color.nar).opacity(found || active ? 0.9:0.22),lineWidth:found ? 1.5:1))
                            .frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY)
                            .onHover { hovered=$0 ? line.id:(hovered == line.id ? nil:hovered) }
                            .onTapGesture { onCopy(line) }
                            .help(line.text)
                            .accessibilityElement().accessibilityLabel(line.text).accessibilityAddTraits(.isButton).accessibilityHint(L10n.text("Copies this line"))
                    }
                }.frame(width:size.width,height:size.height)
                    .clipShape(RoundedRectangle(cornerRadius:6))
                    .shadow(color:.black.opacity(0.12),radius:8,y:2)
                    .frame(minWidth:geo.size.width,minHeight:geo.size.height)
            }
            .gesture(MagnificationGesture().onChanged { value in
                if pinchStart == nil { pinchStart=zoom }
                zoom=min(6,max(1,(pinchStart ?? 1)*value))
            }.onEnded { _ in pinchStart=nil })
        }
    }
}
