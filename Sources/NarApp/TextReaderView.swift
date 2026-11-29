import SwiftUI
import AppKit
import NarCore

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
    let inputs:[URL]
    let onSuccess:(SuccessNotice)->Void
    var token=CancellationToken()
    init(inputs:[URL],onSuccess:@escaping(SuccessNotice)->Void) { self.inputs=inputs;self.onSuccess=onSuccess }

    func read() {
        guard !busy else { return }
        busy=true;refining=false;error=nil;needsPassword=false;copiedAll=false;page=0;token=CancellationToken()
        let source=inputs,password=password,cancel=token,model=self
        Task {
            do {
                let result=try await Task.detached(priority:.userInitiated) {
                    
                    try TextReaderEngine.read(source,password:password.isEmpty ? nil:password,accurate:false,token:cancel) { _,message in Task { @MainActor in model.label=message } }
                }.value
                try cancel.check()
                report=result;text=result.text
                needsPassword=result.errors.contains { $0.hasSuffix("This PDF needs its password.") }
                busy=false
                if !needsPassword,!result.foundNothing { refine(quick:result,password:password,token:cancel) }
            } catch { if !cancel.isCancelled { self.error=error.localizedDescription };busy=false }
        }
    }
    /// The quick read shows at once. The accurate read replaces it when ready, unless the person already edited the text.
    func refine(quick:TextReadReport,password:String,token cancel:CancellationToken) {
        refining=true
        let source=inputs
        Task {
            defer { if token === cancel { refining=false } }
            guard let better=try? await Task.detached(priority:.utility) { try TextReaderEngine.read(source,password:password.isEmpty ? nil:password,accurate:true,token:cancel) }.value,
                  !cancel.isCancelled,token === cancel else { return }
            let untouched=text == quick.text
            let pageIndex=page
            report=better
            if untouched { text=better.text }
            page=min(pageIndex,max(0,better.pages.count-1))
        }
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
            .narAnimation(value:model.busy).onAppear { model.read() }.onDisappear { model.token.cancel() }
    }
    var header:some View {
        HStack(spacing:14) {
            WindowCloseButton().frame(width:26,height:26)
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
            VStack(spacing:10) {
                if let current { PageWithLines(page:current,copiedLine:model.copiedLine) { model.copyLine($0) } }
                HStack(spacing:10) {
                    if pages.count>1 {
                        Button { model.page=max(0,model.page-1) } label:{ Image(systemName:"chevron.left") }.disabled(model.page == 0).buttonStyle(.plain)
                        Text(verbatim:current.map { "\($0.sourceName)\($0.page.map { " · \(L10n.text("page")) \($0)" } ?? "")" } ?? "").lineLimit(1).truncationMode(.middle)
                        Button { model.page=min(pages.count-1,model.page+1) } label:{ Image(systemName:"chevron.right") }.disabled(model.page >= pages.count-1).buttonStyle(.plain)
                    } else if let current { Text(verbatim:current.sourceName).lineLimit(1).truncationMode(.middle) }
                    Spacer()
                    LText(model.copiedLine == nil ? "Click a line to copy it.":"Line copied.").foregroundStyle(model.copiedLine == nil ? Color.secondary:NarPalette.goldInk)
                }.font(.system(size:11)).foregroundStyle(.secondary)
            }.padding(20).frame(minWidth:420,maxWidth:.infinity,maxHeight:.infinity).background(NarPalette.inset.opacity(0.55))
            Divider()
            VStack(alignment:.leading,spacing:22) {
                if !model.report.findings.isEmpty {
                    PanelSection(title:"Found") {
                        ScrollView { VStack(spacing:8) { ForEach(model.report.findings) { finding in findingRow(finding) } } }.frame(maxHeight:200).fixedSize(horizontal:false,vertical:true)
                    }
                }
                PanelSection(title:"Text",trailing:model.refining ? "Improving…":wordCount) {
                    if model.text.isEmpty { LText("No words in this file. Only codes.").font(.system(size:12)).foregroundStyle(.secondary) }
                    else {
                        TextEditor(text:$model.text).font(.system(size:13)).scrollContentBackground(.hidden).padding(8)
                            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
                    }
                }.frame(maxHeight:.infinity,alignment:.top)
                ForEach(model.report.errors,id:\.self) { Text(verbatim:$0).font(.caption).foregroundStyle(.orange) }
                if let error=model.error { LText(error).font(.caption).foregroundStyle(.orange) }
            }.padding(22).frame(width:360).frame(maxHeight:.infinity,alignment:.top)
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
        }.padding(10).narCard(radius:12)
    }
    var footer:some View {
        HStack(spacing:10) {
            Button { model.read() } label:{ Label("Read again",systemImage:"arrow.clockwise") }.buttonStyle(NarButtonStyle(.quiet)).disabled(model.busy)
            Spacer()
            Button { model.saveText() } label:{ LText("Save as Text…") }.buttonStyle(NarButtonStyle(.secondary)).disabled(model.busy || model.text.isEmpty)
            Button { model.copyAll() } label:{ LText(model.copiedAll ? "Copied":"Copy Text") }.buttonStyle(NarButtonStyle(.primary)).disabled(model.busy || model.text.isEmpty).keyboardShortcut("c",modifiers:[.command,.shift])
        }.padding(.horizontal,20).padding(.vertical,14)
    }
}

/// The page with a soft box over each line Nar read. A click copies that line.
private struct PageWithLines:View {
    let page:TextPage
    let copiedLine:UUID?
    let onCopy:(TextLine)->Void
    @State private var hovered:UUID?
    var body:some View {
        GeometryReader { geo in
            let w=CGFloat(page.image.width),h=CGFloat(page.image.height)
            let scale=min(geo.size.width/max(1,w),geo.size.height/max(1,h))
            let size=CGSize(width:w*scale,height:h*scale)
            ZStack(alignment:.topLeading) {
                Image(decorative:page.image,scale:1).resizable().interpolation(.high).frame(width:size.width,height:size.height)
                ForEach(page.lines) { line in
                    let r=CGRect(x:line.box.minX*size.width,y:line.box.minY*size.height,width:line.box.width*size.width,height:line.box.height*size.height).insetBy(dx:-3,dy:-2)
                    let active=hovered == line.id || copiedLine == line.id
                    RoundedRectangle(cornerRadius:3).fill(Color.nar.opacity(copiedLine == line.id ? 0.4:active ? 0.25:0.10))
                        .overlay(RoundedRectangle(cornerRadius:3).strokeBorder(Color.nar.opacity(active ? 0.9:0.35),lineWidth:1))
                        .frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY)
                        .onHover { hovered=$0 ? line.id:(hovered == line.id ? nil:hovered) }
                        .onTapGesture { onCopy(line) }
                        .help(line.text)
                        .accessibilityElement().accessibilityLabel(line.text).accessibilityAddTraits(.isButton).accessibilityHint(L10n.text("Copies this line"))
                }
            }.frame(width:size.width,height:size.height)
                .clipShape(RoundedRectangle(cornerRadius:6))
                .shadow(color:.black.opacity(0.12),radius:8,y:2)
                .position(x:geo.size.width/2,y:geo.size.height/2)
        }
    }
}
