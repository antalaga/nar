import SwiftUI
import AppKit
import NarCore

/// Runs a text action with the AI service in use and holds the result as it is written.
@MainActor final class TextActionModel:ObservableObject {
    @Published var action:TextAction
    @Published var language:String
    @Published var result=""
    @Published var working=false
    @Published var error:String?
    @Published var copied=false
    /// How simple Explain Simpler writes; see TextAction.simplicityInstruction.
    @Published var simplicity:Int
    let text:String
    private var task:Task<Void,Never>?
    init(text:String,action:TextAction) {
        self.text=text;self.action=action;self.language=TextActionSettings.shared.preferredLanguage;self.simplicity=TextActionSettings.shared.simplicity
    }
    func run() {
        task?.cancel();result="";error=nil;copied=false
        guard var connection=AIConnectionStore.shared.activeConnection() else { error=L10n.text("Connect an AI service in Settings › AI first.");return }
        connection.webSearch=false
        let settings=TextActionSettings.shared
        if action == .translate { settings.used(language) }
        let message=TextAction.message(prompt:settings.prompt(action),language:language,text:text,extra:action == .simplify ? TextAction.simplicityInstruction(simplicity,words:text.split(whereSeparator:\.isWhitespace).count):"")
        working=true
        task=Task { [weak self] in
            do {
                for try await piece in AIChat.stream(connection,system:TextAction.system,messages:[AIChatMessage(role:.user,text:message)]) {
                    guard let self,!Task.isCancelled else { return }
                    if case .text(let part)=piece { self.result+=part }
                }
                self?.result=self?.result.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            } catch { if !Task.isCancelled { self?.error=error.localizedDescription } }
            self?.working=false
        }
    }
    func choose(_ next:TextAction) { guard next != action || error != nil else { return };action=next;run() }
    /// A new level writes the explanation again. It is for this window only: the next window starts
    /// again at the level chosen in Settings › Text (Simple unless changed there).
    func simplify(to level:Int) { guard level != simplicity || error != nil else { return };simplicity=level;action = .simplify;run() }
    func translate(to next:String) { language=next;action = .translate;run() }
    func copy() {
        // The bold marks are for the window only; the copied text is plain.
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(result.replacingOccurrences(of:"**",with:""),forType:.string)
        copied=true
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);copied=false }
    }
    func cancel() { task?.cancel() }
}

struct TextActionView:View {
    @ObservedObject var model:TextActionModel
    let onClose:()->Void
    var body:some View {
        VStack(spacing:0) {
        ToolWindowHeader(symbol:model.action.symbol,title:model.action.title)
        Divider()
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:6) {
                ForEach(TextAction.allCases) { action in
                    Button { model.choose(action) } label:{ Label { LText(action.title) } icon:{ Image(systemName:action.symbol) }.lineLimit(1) }
                        .buttonStyle(NarButtonStyle(model.action == action ? .secondary:.quiet))
                }
            }
            if model.action == .translate { languageBar }
            HStack(alignment:.top,spacing:12) {
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    if let error=model.error { Text(verbatim:error).font(.system(size:15)).foregroundStyle(.red) }
                    else if model.result.isEmpty && model.working { HStack(spacing:8) { ProgressView().controlSize(.small);LText("Writing…").font(.system(size:15)).foregroundStyle(.secondary) } }
                    else { TextActionResult(text:model.result) }
                }.padding(.horizontal,22).padding(.vertical,20).frame(maxWidth:.infinity,alignment:.leading)
            }
            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
            if model.action == .simplify { SimplicitySlider(level:model.simplicity) { model.simplify(to:$0) } }
            }
            HStack {
                HStack(spacing:6) {
                    Image(systemName:"text.quote").foregroundStyle(.tertiary)
                    Text(verbatim:model.text.replacingOccurrences(of:"\n",with:" ")).lineLimit(1).truncationMode(.tail)
                }.font(.system(size:12)).foregroundStyle(.secondary).help(model.text)
                Spacer(minLength:12)
                if model.working { ProgressView().controlSize(.small) }
                Button { model.copy() } label:{ Label { LText(model.copied ? "Copied":"Copy") } icon:{ Image(systemName:model.copied ? "checkmark":"doc.on.doc") } }
                    .buttonStyle(NarButtonStyle(.primary)).disabled(model.result.isEmpty).keyboardShortcut("c",modifiers:[.command,.shift])
            }
        }
        .padding(18)
        }
        .frame(minWidth:560,minHeight:360).background(NarPalette.canvas).tint(.nar)
        .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false })
    }
    /// The preferred language and the recent ones as buttons; every other language in a menu.
    private var languageBar:some View {
        let settings=TextActionSettings.shared
        let quick=[settings.preferredLanguage]+settings.recentLanguages.filter { $0 != settings.preferredLanguage }
        let shown=quick.contains(model.language) ? quick:[model.language]+quick
        return HStack(spacing:6) {
            LText("To").font(.system(size:12)).foregroundStyle(.secondary)
            ForEach(shown,id:\.self) { language in
                Button { model.translate(to:language) } label:{ Text(verbatim:L10n.text(language)) }
                    .buttonStyle(NarButtonStyle(model.language == language ? .secondary:.quiet,compact:true))
            }
            Menu {
                ForEach(TextAction.languages.filter { !shown.contains($0) },id:\.self) { language in
                    Button(L10n.text(language)) { model.translate(to:language) }
                }
            } label:{ LText("Other language") }.menuStyle(.borderlessButton).fixedSize()
            Spacer()
        }
    }
}

/// The result, set for easy reading: larger type, open line spacing, paragraphs and bullets apart.
/// All in the regular weight: no bold.
struct TextActionResult:View {
    let text:String
    private var blocks:[String] {
        text.components(separatedBy:"\n").map { Substring($0.trimmingCharacters(in:.whitespaces)) }.split(whereSeparator:\.isEmpty).flatMap { lines -> [String] in
            // A run of bullets becomes one block per bullet; other lines of a paragraph stay together.
            lines.allSatisfy(Self.isBullet) ? lines.map { String($0) }:[lines.map { String($0) }.joined(separator:"\n")]
        }
    }
    static func isBullet(_ line:Substring)->Bool { line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ") }
    /// Plain text: any ** marks the AI still writes are dropped.
    private func styled(_ value:String)->String { value.replacingOccurrences(of:"**",with:"") }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            ForEach(Array(blocks.enumerated()),id:\.offset) { _,block in
                if Self.isBullet(Substring(block)) {
                    HStack(alignment:.firstTextBaseline,spacing:10) {
                        Circle().fill(Color.nar).frame(width:6,height:6).alignmentGuide(.firstTextBaseline) { $0[.bottom]-1 }
                        Text(verbatim:styled(String(block.dropFirst(2)))).font(.system(size:16)).lineSpacing(5)
                    }
                } else {
                    Text(verbatim:styled(block)).font(.system(size:16)).lineSpacing(6)
                }
            }
        }
        .foregroundStyle(.primary).textSelection(.enabled).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// A vertical scale on the right of Explain Simpler. Down is simpler; every level writes for adults.
struct SimplicitySlider:View {
    let level:Int
    let onChange:(Int)->Void
    @State private var dragged:Int?
    private let range=TextAction.simplicityLevels
    var body:some View {
        let shown=dragged ?? level
        VStack(spacing:8) {
            LText("Simple").font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
            GeometryReader { geometry in
                let step=geometry.size.height/CGFloat(range.count-1)
                ZStack(alignment:.top) {
                    Capsule().fill(NarPalette.border).frame(width:4).frame(maxHeight:.infinity)
                    Capsule().fill(Color.nar).frame(width:4,height:step*CGFloat(shown-range.lowerBound))
                    ForEach(Array(range),id:\.self) { value in
                        Circle().fill(value <= shown ? Color.nar:NarPalette.border).frame(width:8,height:8).offset(y:step*CGFloat(value-range.lowerBound)-4)
                    }
                    Circle().fill(.white).overlay(Circle().strokeBorder(Color.nar,lineWidth:3)).frame(width:20,height:20).shadow(color:.black.opacity(0.18),radius:2,y:1)
                        .offset(y:step*CGFloat(shown-range.lowerBound)-10)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { value in
                    dragged=min(range.upperBound,max(range.lowerBound,range.lowerBound+Int((value.location.y/step).rounded())))
                }.onEnded { _ in if let dragged { onChange(dragged) };dragged=nil })
            }.padding(.vertical,10)
            LText("Simplest").font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
        }
        .frame(width:56).padding(.vertical,6)
        .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
        .accessibilityElement().accessibilityLabel(L10n.text("Simplicity")).accessibilityValue("\(level) / \(range.upperBound)")
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment:onChange(min(range.upperBound,level+1));case .decrement:onChange(max(range.lowerBound,level-1));default:break }
        }
        .help(L10n.text(TextAction.simplicityNames[level-1]))
    }
}

/// The floating window for one text action. It opens near the pointer and stays above other apps.
@MainActor final class TextActionWindow:NSObject,NSWindowDelegate {
    private static var open:[TextActionWindow]=[]
    private let panel:NSPanel
    private let model:TextActionModel
    private init(text:String,action:TextAction) {
        model=TextActionModel(text:text,action:action)
        // The same window as the other Nar tools: no title bar, a large close button in the header.
        panel=ToolPanel(contentRect:NSRect(x:0,y:0,width:640,height:460),styleMask:[.borderless,.closable,.resizable],backing:.buffered,defer:false)
        super.init()
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true;panel.isFloatingPanel=true;panel.level = .floating
        panel.hidesOnDeactivate=false;panel.isReleasedWhenClosed=false;panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.title=L10n.text(action.title);panel.delegate=self
        let hosting=NSHostingView(rootView:TextActionView(model:model) { [weak self] in self?.panel.close() }.narLanguage())
        hosting.wantsLayer=true;hosting.layer?.cornerRadius=24;hosting.layer?.masksToBounds=true;panel.contentView=hosting
        panel.minSize=NSSize(width:560,height:360)
        let pointer=NSEvent.mouseLocation,visible=(NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let size=panel.frame.size
        panel.setFrameOrigin(NSPoint(x:max(visible.minX,min(visible.maxX-size.width,pointer.x-size.width/2)),y:max(visible.minY,min(visible.maxY-size.height,pointer.y-size.height-20))))
    }
    static func show(text:String,action:TextAction) {
        let window=TextActionWindow(text:text,action:action)
        open.append(window)
        window.panel.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        window.model.run()
    }
    func windowWillClose(_ notification:Notification) { model.cancel();Self.open.removeAll { $0 === self } }
}
