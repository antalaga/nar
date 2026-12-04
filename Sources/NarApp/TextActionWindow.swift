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
        let message=TextAction.message(prompt:settings.prompt(action),language:language,text:text,extra:action == .simplify ? TextAction.simplicityInstruction(simplicity):"")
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
    /// A new level writes the explanation again. The choice is kept for next time.
    func simplify(to level:Int) { guard level != simplicity || error != nil else { return };simplicity=level;TextActionSettings.shared.simplicity=level;action = .simplify;run() }
    func translate(to next:String) { language=next;action = .translate;run() }
    func copy() {
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(result,forType:.string)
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
            if model.action == .simplify { SimplicitySlider(level:model.simplicity) { model.simplify(to:$0) } }
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    if let error=model.error { Text(verbatim:error).foregroundStyle(.red) }
                    else if model.result.isEmpty && model.working { HStack(spacing:8) { ProgressView().controlSize(.small);LText("Writing…").foregroundStyle(.secondary) } }
                    else { Text(verbatim:model.result).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                }.font(.system(size:14)).padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }
            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
            }
            HStack {
                Text(verbatim:model.text.replacingOccurrences(of:"\n",with:" ")).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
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

/// A vertical scale beside Explain Simpler. Down is simpler; even the top is simpler than the text.
struct SimplicitySlider:View {
    let level:Int
    let onChange:(Int)->Void
    @State private var dragged:Int?
    private let range=TextAction.simplicityLevels
    var body:some View {
        let shown=dragged ?? level
        VStack(spacing:8) {
            LText("Simpler").font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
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
        .help(L10n.text("Drag down for a simpler explanation, up for more detail."))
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
