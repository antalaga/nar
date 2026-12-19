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

/// Asks the text to scroll to a paragraph. The count makes a second click on the same line scroll again.
struct ReaderReveal:Equatable { let paragraph:UUID; let count:Int }

@MainActor final class TextReaderModel:ObservableObject {
    @Published var report=TextReadReport() { didSet { updateReading() } }
    @Published var busy=false
    @Published var label=""
    @Published var password=""
    @Published var needsPassword=false
    @Published var error:String?
    @Published var page=0 { didSet { copiedAll=false;updateReading() } }
    /// The paragraphs of the current page, and the paragraph that shows each of its lines.
    @Published private(set) var paragraphs:[TextBlock]=[]
    private(set) var paragraphOfLine:[UUID:UUID]=[:]
    /// The paragraph under the pointer, in the text or on the image. Both sides mark it.
    @Published var pointed:UUID?
    @Published var pointedCode:UUID?
    @Published var reveal:ReaderReveal?
    @Published var copiedAll=false
    @Published var copiedLine:UUID?
    @Published var copiedBlock:UUID?
    @Published var copiedFinding:UUID?
    /// True while the accurate read runs after the quick one is on screen.
    @Published var refining=false
    @Published var zoom:CGFloat=1
    let inputs:[URL]
    let onSuccess:(SuccessNotice)->Void
    var token=CancellationToken()
    init(inputs:[URL],onSuccess:@escaping(SuccessNotice)->Void) { self.inputs=inputs;self.onSuccess=onSuccess }

    /// Reads with the accurate reader and shows its result directly. Only when it is slow (its first run
    /// after Nar is updated) does the quick result show meanwhile, to be replaced when the accurate one is ready.
    func read() {
        guard !busy, !refining else { return }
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
                var better=try await accurate.value
                guard !cancel.isCancelled,token === cancel else { return }
                let pageIndex=page
                better.keepMissingResults(from: quick)
                report=better;copiedAll=false
                page=min(pageIndex,max(0,better.pages.count-1))
                refining=false
            } catch { if !cancel.isCancelled { self.error=error.localizedDescription };busy=false;refining=false }
        }
    }
    func updateReading() {
        guard report.pages.indices.contains(page) else { paragraphs=[];paragraphOfLine=[:];return }
        let reading=report.pages[page].reading
        paragraphs=reading.paragraphs;paragraphOfLine=reading.paragraphOfLine
        pointed=nil
    }
    /// The paragraph that was copied last, from the text or from a line on the image.
    var copiedParagraph:UUID? { copiedBlock ?? copiedLine.flatMap { paragraphOfLine[$0] } }
    func present(_ result:TextReadReport,cancel:CancellationToken) {
        guard !cancel.isCancelled else { return }
        report=result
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
    func copyAll() {
        guard copy(report.layoutText) else { error="Could not copy the text.";return }
        copiedAll=true
        onSuccess(SuccessNotice(title:"Text copied.",detail:"Ready to paste."))
    }
    func copy(_ string:String)->Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(string,forType:.string)
    }
    func copyLine(_ line:TextLine) {
        guard copy(line.text) else { return }
        copiedLine=line.id
        if let paragraph=paragraphOfLine[line.id] { reveal=ReaderReveal(paragraph:paragraph,count:(reveal?.count ?? 0)+1) }
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);if copiedLine == line.id { copiedLine=nil } }
    }
    func copyBlock(_ block:TextBlock) {
        guard copy(block.text) else { return }
        copiedBlock=block.id
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);if copiedBlock == block.id { copiedBlock=nil } }
    }
    func copyFinding(_ finding:TextFinding) {
        guard copy(finding.value) else { return }
        copiedFinding=finding.id
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);if copiedFinding == finding.id { copiedFinding=nil } }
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
        }.frame(minWidth:820,minHeight:520).background(NarPalette.canvas).tint(.nar)
            .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false })
            .uiAuditStatus(model.busy || model.refining || model.report.pages.isEmpty ? "reading" : "ready")
            .narAnimation(value:model.busy).onAppear { model.read() }.onDisappear { model.token.cancel() }
    }
    var header:some View {
        HStack(spacing:14) {
            WindowCloseButton().frame(width:34,height:34)
            ZStack {
                WindowDragRegion()
                HStack(spacing:13) {
                    Image(systemName:"text.viewfinder").font(.system(size:19,weight:.medium)).foregroundStyle(Color.nar).frame(width:44,height:44).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:14))
                    LText("Read Text").font(.system(size:21,weight:.bold,design:.rounded)).tracking(-0.5)
                    Spacer()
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
                if pages.count>1 { pageSwitch }
                if let current {
                    PageWithLines(page:current,paragraphOfLine:model.paragraphOfLine,pointed:$model.pointed,pointedCode:$model.pointedCode,copiedLine:model.copiedLine,copiedBlock:model.copiedBlock,copyCode:model.copyFinding,zoom:$model.zoom) { model.copyLine($0) }
                        .overlay(alignment:.bottomTrailing) {
                            ZoomControl(zoom:$model.zoom).padding(.vertical,2).background(.regularMaterial,in:Capsule()).environment(\.colorScheme,.dark).padding(12)
                        }
                        .padding(16)
                }
            }.frame(minWidth:400,maxWidth:.infinity,maxHeight:.infinity).background(NarPalette.inset.opacity(0.55))
            Divider()
            readingPanel.padding(18).frame(width:440).frame(maxHeight:.infinity)
        }
    }
    var pageSwitch: some View {
        HStack(spacing:10) {
            Button { model.page=max(0,model.page-1) } label:{ Image(systemName:"chevron.left").frame(width:22,height:22) }.disabled(model.page == 0).help(L10n.text("Previous page"))
            Text(verbatim:current.map { page in
                let files=Set(pages.map(\.sourceName)).count
                return (files>1 ? page.sourceName+" · ":"")+L10n.text("Page \(model.page+1) of \(pages.count)")
            } ?? "").font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
            Button { model.page=min(pages.count-1,model.page+1) } label:{ Image(systemName:"chevron.right").frame(width:22,height:22) }.disabled(model.page >= pages.count-1).help(L10n.text("Next page"))
        }.buttonStyle(.plain).padding(.top,12)
    }
    /// The words as one reading sheet, any codes and links below it, and one button to copy everything.
    var readingPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                if let current, !current.lines.isEmpty {
                    ReaderList(blocks: model.paragraphs, copied: model.copiedParagraph, pointed: $model.pointed, reveal: model.reveal, copy: model.copyBlock)
                } else {
                    LText(model.report.codes.isEmpty ? "No words found.":"No words found. Codes are listed below.").font(.system(size:12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NarPalette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.07), radius: 10, y: 3)
            .overlay(alignment: .topTrailing) {
                if model.refining { ProgressView().controlSize(.mini).padding(12).help(L10n.text("Improving…")) }
            }
            .uiAuditProbe("reader.words")
            let findings = model.report.codes + model.report.findings.filter { $0.kind != .code }
            if !findings.isEmpty {
                ScrollView { VStack(spacing:6) { ForEach(findings) { finding in findingRow(finding) } } }.frame(maxHeight:176).fixedSize(horizontal:false,vertical:true).uiAuditProbe("reader.findings")
            }
            ForEach(model.report.errors,id:\.self) { Text(verbatim:$0).font(.caption).foregroundStyle(.orange) }
            if let error=model.error { LText(error).font(.caption).foregroundStyle(.orange) }
            Button { model.copyAll() } label: {
                Label(L10n.text(model.copiedAll ? "Copied" : "Copy All"), systemImage: model.copiedAll ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(NarButtonStyle(.primary)).keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(model.report.layoutText.isEmpty)
        }
    }
    func findingRow(_ finding:TextFinding)->some View {
        let symbol=["code":finding.detail == "QR" ? "qrcode":"barcode","link":"link","email":"envelope","phone":"phone"][finding.kind.rawValue] ?? "doc"
        return HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:13)).foregroundStyle(NarPalette.goldInk).frame(width:20)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:finding.value).font(.system(size:12,weight:.medium)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let detail=finding.detail { Text(verbatim:detail).font(.system(size:10)).foregroundStyle(.secondary) }
            }
            Spacer(minLength:4)
            if let url=finding.url, finding.kind != .code || ["http","https","mailto","tel"].contains(url.scheme?.lowercased() ?? "") { Button { NSWorkspace.shared.open(url) } label:{ LText("Open") }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
            Button { model.copyFinding(finding) } label:{ Image(systemName:model.copiedFinding == finding.id ? "checkmark":"doc.on.doc") }.buttonStyle(NarButtonStyle(.secondary,compact:true)).help(L10n.text("Copy")).accessibilityLabel(L10n.text("Copy"))
        }.padding(.horizontal,10).padding(.vertical,8).narCard(radius:10)
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.nar.opacity(model.pointedCode == finding.id ? 0.8:0),lineWidth:1.5))
            .onHover { inside in if finding.box != nil { model.pointedCode=inside ? finding.id:(model.pointedCode == finding.id ? nil:model.pointedCode) } }
    }
}

/// The page with a soft box over each line Nar read. A click copies that line and shows its paragraph
/// in the text. The lines of the paragraph under the pointer, here or in the text, are marked together.
/// Zoom with the buttons or a pinch, then scroll.
private struct PageWithLines:View {
    let page:TextPage
    let paragraphOfLine:[UUID:UUID]
    @Binding var pointed:UUID?
    @Binding var pointedCode:UUID?
    let copiedLine:UUID?
    let copiedBlock:UUID?
    let copyCode:(TextFinding)->Void
    @Binding var zoom:CGFloat
    let onCopy:(TextLine)->Void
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
                        let paragraph=paragraphOfLine[line.id]
                        let copied=copiedLine == line.id || copiedBlock != nil && paragraph == copiedBlock
                        let active=paragraph != nil && pointed == paragraph
                        RoundedRectangle(cornerRadius:3).fill(Color.nar.opacity(copied ? 0.4:active ? 0.22:0.06))
                            .overlay(RoundedRectangle(cornerRadius:3).strokeBorder(Color.nar.opacity(active || copied ? 0.9:0.22),lineWidth:1))
                            .frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY)
                            .onHover { inside in
                                guard let paragraph else { return }
                                pointed=inside ? paragraph:(pointed == paragraph ? nil:pointed)
                            }
                            .onTapGesture { onCopy(line) }
                            .help(line.text)
                            .accessibilityElement().accessibilityLabel(line.text).accessibilityAddTraits(.isButton).accessibilityHint(L10n.text("Copies this line"))
                    }
                    ForEach(page.codes) { code in
                        if let box = code.box {
                            let active = pointedCode == code.id
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.nar.opacity(active ? 0.18 : 0))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.nar, lineWidth: active ? 3 : 2))
                                .frame(width: box.width * size.width, height: box.height * size.height)
                                .contentShape(Rectangle())
                                .onTapGesture { copyCode(code) }
                                .onHover { inside in pointedCode = inside ? code.id : (pointedCode == code.id ? nil : pointedCode) }
                                .help(code.value)
                                .accessibilityLabel("Copy " + (code.detail ?? "barcode"))
                                .accessibilityAddTraits(.isButton)
                                .offset(x: box.minX * size.width, y: box.minY * size.height)
                        }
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

/// The text as the image shows it: titles and headings larger, a paragraph for each block of lines,
/// and the rows of a form with the label on the left and the value on the right.
/// A click copies a paragraph. The pointer marks its lines on the image.
struct ReaderList: View {
    let blocks: [TextBlock]
    let copied: UUID?
    @Binding var pointed: UUID?
    let reveal: ReaderReveal?
    let copy: (TextBlock) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                        Button { copy(block) } label: {
                            content(block)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, block.isRow ? 4 : 6)
                                .background(Color.nar.opacity(copied == block.id ? 0.28 : pointed == block.id ? 0.12 : 0),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, index > 0 && block.size != .body ? 10 : 0)
                        .padding(.top, index > 0 && block.isRow && !blocks[index - 1].isRow ? 6 : 0)
                        .onHover { inside in pointed = inside ? block.id : (pointed == block.id ? nil : pointed) }
                        .help(L10n.text("Click to copy"))
                        .id(block.id)
                    }
                }.padding(12)
            }
            .onChange(of: reveal) { reveal in
                guard let reveal else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(reveal.paragraph, anchor: .center) }
            }
        }
    }

    @ViewBuilder private func content(_ block: TextBlock) -> some View {
        if block.isRow {
            let cells = block.cells
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ForEach(cells.indices, id: \.self) { index in
                    if index > 0 { Spacer(minLength: 16) }
                    Text(verbatim: cells[index]).font(font(block.size))
                        .foregroundStyle(index > 0 ? Color.secondary : Color.primary)
                        .multilineTextAlignment(index > 0 ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text(verbatim: block.text).font(font(block.size)).lineSpacing(block.size == .body ? 4 : 2)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func font(_ size: TextBlock.Size) -> Font {
        switch size {
        case .title: return .system(size: 22, weight: .bold)
        case .heading: return .system(size: 18, weight: .semibold)
        case .body: return .system(size: 15)
        }
    }
}
