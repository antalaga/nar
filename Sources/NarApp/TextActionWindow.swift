import SwiftUI
import AppKit
import NarCore

/// Runs one text action with the AI service in use and holds the result as it is written.
@MainActor final class TextActionModel:ObservableObject {
    let action:TextAction
    let text:String
    /// The language of the text, by its name in TextAction.languages, when it is clear.
    let source:String?
    @Published var language:String
    @Published var result=""
    @Published var working=false
    @Published var error:String?
    @Published var copied=false
    /// How simple Explain Simpler writes; see TextAction.simplicityInstruction.
    @Published var simplicity:Int
    @Published var extras:Set<ExplainExtra>
    /// How Correct writes. Each window starts with As written, so nothing but mistakes changes unasked.
    @Published var style=TextStyle.asWritten
    /// What Correct changed, when the answer is complete.
    @Published var changes:TextChanges?
    @Published var showsChanges=true
    private var task:Task<Void,Never>?
    /// Finished answers, so a language or level that was used before shows at once.
    private var finished:[String:String]=[:]
    private var key:String { action == .translate ? language:action == .correct ? style.rawValue:action == .simplify ? ([String(simplicity)]+extras.map(\.rawValue).sorted()).joined(separator:"+"):"" }
    init(text:String,action:TextAction) {
        let settings=TextActionSettings.shared
        self.text=text;self.action=action;simplicity=settings.simplicity;extras=settings.extras
        source=action == .translate ? TextAction.language(of:text):nil
        language=TextAction.target(source:source,preferred:settings.preferredLanguage,recent:settings.recentLanguages)
    }
    /// Starts the window. Correct first leaves two seconds to choose a style, so only one request is sent:
    /// the chosen style, or As written when nothing is chosen.
    func start() { run(wait:action == .correct ? 2:0,quiet:true) }
    /// `wait` leaves time for a second click, so two quick choices make one request. `quiet` shows
    /// no progress in that time, because nothing has started yet.
    func run(wait:Double=0,quiet:Bool=false) {
        task?.cancel();result="";error=nil;copied=false;changes=nil;working=false
        if let done=finished[key] { finish(done);return }
        guard var connection=AIConnectionStore.shared.activeConnection() else { error=L10n.text("Connect an AI service in Settings › AI first.");return }
        connection.webSearch=false
        let settings=TextActionSettings.shared
        let prompt=action == .correct ? TextAction.correctPrompt(style,asWritten:settings.prompt(.correct)):settings.prompt(action)
        let message=action.message(prompt:prompt,language:language,text:text,extra:action == .simplify ? TextAction.simplicityInstruction(simplicity,words:text.split(whereSeparator:\.isWhitespace).count,extras:extras):"")
        let humanizes=action == .correct && style == .humanize
        working = !quiet || wait == 0
        task=Task { [weak self,text,connection] in
            do {
                if wait>0 { try await Task.sleep(nanoseconds:UInt64(wait*1_000_000_000)) }
                guard let model=self,!Task.isCancelled else { return }
                model.working=true
                if humanizes {
                    // Each value is the whole text so far.
                    for try await whole in Humanizer.write(text,ask:{ TextActionModel.parts(connection,$0) }) {
                        guard let self,!Task.isCancelled else { return }
                        self.result=whole
                    }
                } else {
                    for try await part in TextActionModel.parts(connection,message) {
                        guard let self,!Task.isCancelled else { return }
                        self.result+=part
                    }
                }
                // A stopped request must not touch the answer that replaced it.
                guard let self,!Task.isCancelled else { return }
                self.finish(self.result)
            } catch {
                guard let self,!Task.isCancelled else { return }
                self.error=error.localizedDescription
            }
            self?.working=false
        }
    }
    /// Sends one request and gives the parts of the answer.
    nonisolated private static func parts(_ connection:AIConnection,_ message:String)->AsyncThrowingStream<String,Error> {
        AsyncThrowingStream { continuation in
            let task=Task {
                do {
                    for try await piece in AIChat.stream(connection,system:TextAction.system,messages:[AIChatMessage(role:.user,text:message)]) {
                        if case .text(let part)=piece { continuation.yield(part) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }
    func finish(_ answer:String) {
        result=plain(answer).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !result.isEmpty else { return }
        finished[key]=result
        if action == .correct {
            changes=TextChanges(from:text.trimmingCharacters(in:.whitespacesAndNewlines),to:result)
            // A new style changes many words, so the clean text shows first.
            showsChanges=style == .asWritten && changes?.isRewrite == false
        }
    }
    /// Drops the bold marks an AI service adds. Marks that are in the user's own text stay.
    func plain(_ value:String)->String { text.contains("**") ? value:value.replacingOccurrences(of:"**",with:"") }
    /// A new level writes the explanation again. It is for this window only: the next window starts
    /// again at the level chosen in Settings › AI (Simple unless changed there).
    func simplify(to level:Int) { guard level != simplicity || error != nil else { return };simplicity=level;run(wait:0.6) }
    func set(_ extra:ExplainExtra,_ on:Bool) {
        if on { extras.insert(extra) } else { extras.remove(extra) }
        TextActionSettings.shared.extras=extras;run(wait:0.6)
    }
    func write(_ next:TextStyle) { guard next != style || error != nil else { return };style=next;run(wait:0.6) }
    func translate(to next:String) { guard next != language || error != nil else { return };language=next;TextActionSettings.shared.use(next);run() }
    func copy() {
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(plain(result),forType:.string)
        copied=true
        Task { try? await Task.sleep(nanoseconds:1_200_000_000);copied=false }
    }
    func cancel() { task?.cancel() }
}

/// One window for one action. All four share the frame and the footer; the middle is made for the action:
/// Translate has both texts side by side, Explain Simpler has the scale, Correct has the styles and marks the changed words,
/// and Summarize sets the main point apart.
struct TextActionView:View {
    @ObservedObject var model:TextActionModel
    var body:some View {
        VStack(spacing:0) {
            ToolWindowHeader(symbol:model.action.symbol,title:model.action.title)
            Divider()
            VStack(alignment:.leading,spacing:12) {
                switch model.action {
                case .translate:
                    HStack(spacing:12) {
                        VStack(alignment:.leading,spacing:8) {
                            // The same height as the language button on the other side.
                            Text(verbatim:model.source.map(L10n.text) ?? " ").font(.system(size:12,weight:.medium)).foregroundStyle(.secondary).padding(.leading,4).frame(height:28)
                            TextActionPane(text:model.text,quiet:true) { TextActionResult(text:model.text,quiet:true) }
                        }
                        VStack(alignment:.leading,spacing:8) {
                            LanguageMenu(model:model).frame(height:28)
                            answer { TextActionResult(text:model.plain(model.result)) }
                        }
                    }
                case .simplify:
                    HStack(spacing:12) {
                        answer { TextActionResult(text:model.plain(model.result)) }
                        SimplicitySlider(level:model.simplicity) { model.simplify(to:$0) }
                    }
                case .correct:
                    Picker("Style",selection:Binding(get:{ model.style },set:{ model.write($0) })) {
                        ForEach(TextStyle.allCases) { LText($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    answer { CorrectedText(text:model.plain(model.result),changes:model.showsChanges ? model.changes:nil) }
                case .summarize:
                    answer { TextActionResult(text:model.plain(model.result),leads:true) }
                }
                footer
            }
            .padding(18)
        }
        .frame(minWidth:model.action == .translate ? 680:520,minHeight:360).background(NarPalette.canvas).tint(.nar)
        .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false })
    }
    /// The answer, or what stands in its place while there is none.
    private func answer<Content:View>(@ViewBuilder _ content:@escaping ()->Content)->some View {
        TextActionPane(text:model.result) {
            if let error=model.error {
                VStack(alignment:.leading,spacing:12) {
                    Text(verbatim:error).font(.system(size:15)).foregroundStyle(.red).textSelection(.enabled)
                    Button { model.run() } label:{ LText("Try Again") }.buttonStyle(NarButtonStyle(.secondary,compact:true))
                }
            } else if model.result.isEmpty && model.working {
                HStack(spacing:8) { ProgressView().controlSize(.small);LText("Writing…").font(.system(size:15)).foregroundStyle(.secondary) }
            } else { content() }
        }
    }
    private var footer:some View {
        HStack(spacing:10) {
            switch model.action {
            case .translate,.summarize:EmptyView()
            case .simplify:
                HStack(spacing:18) {
                    ForEach(ExplainExtra.allCases) { extra in
                        Toggle(isOn:Binding(get:{ model.extras.contains(extra) },set:{ model.set(extra,$0) })) { LText(extra.title) }.toggleStyle(.checkbox)
                    }
                }.font(.system(size:13))
            case .correct:
                if let changes=model.changes {
                    if changes.count == 0 { if model.style == .asWritten { Label { LText("No mistakes found") } icon:{ Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nar) }.font(.system(size:13)) } }
                    else { Toggle(isOn:$model.showsChanges) { LText("Show changes") }.toggleStyle(.checkbox).font(.system(size:13)) }
                }
            }
            Spacer(minLength:12)
            if model.working && !model.result.isEmpty { ProgressView().controlSize(.small) }
            Button { model.copy() } label:{ Label { LText(model.copied ? "Copied":"Copy") } icon:{ Image(systemName:model.copied ? "checkmark":"doc.on.doc") } }
                .buttonStyle(NarButtonStyle(.primary)).disabled(model.result.isEmpty || model.working || model.error != nil).keyboardShortcut("c",modifiers:[.command,.shift])
        }
    }
}

/// A scrolling text area. Arabic, Hebrew and similar text starts on the right.
struct TextActionPane<Content:View>:View {
    let text:String
    var quiet=false
    @ViewBuilder let content:()->Content
    var body:some View {
        ScrollView {
            content().padding(.horizontal,22).padding(.vertical,20).frame(maxWidth:.infinity,alignment:.leading)
        }
        .environment(\.layoutDirection,TextAction.isRightToLeft(text) ? .rightToLeft:.leftToRight)
        .background(quiet ? NarPalette.inset:NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
    }
}

/// The language to translate into. The menu starts with the languages used lately.
struct LanguageMenu:View {
    @ObservedObject var model:TextActionModel
    var body:some View {
        let settings=TextActionSettings.shared
        let recent=([settings.preferredLanguage]+settings.recentLanguages).filter { $0 != model.source }
        Menu {
            Section { ForEach(recent,id:\.self,content:row) }
            Section { ForEach(TextAction.languages.filter { !recent.contains($0) },id:\.self,content:row) }
        } label:{ Text(verbatim:L10n.text(model.language)) }
        .menuStyle(.button).buttonStyle(.bordered).fixedSize()
        .accessibilityLabel(L10n.text("Translate into")).accessibilityValue(L10n.text(model.language))
    }
    private func row(_ language:String)->some View {
        Toggle(L10n.text(language),isOn:Binding(get:{ model.language == language },set:{ _ in model.translate(to:language) }))
    }
}

/// The corrected text in its own layout. Old words are struck through; new words are lit.
struct CorrectedText:View {
    let text:String
    let changes:TextChanges?
    private var marked:AttributedString {
        guard let changes else { return AttributedString(text) }
        var all=AttributedString()
        for part in changes.parts {
            guard part.isChange else { all+=AttributedString(part.kept);continue }
            if !part.removed.isEmpty {
                var old=AttributedString(part.removed);old.strikethroughStyle = .single;old.foregroundColor = .secondary;all+=old
                if part.removed.last != " ",!part.added.isEmpty { all+=AttributedString(" ") }
            }
            if !part.added.isEmpty { var new=AttributedString(part.added);new.backgroundColor=Color.nar.opacity(0.28);all+=new }
        }
        return all
    }
    var body:some View {
        Text(marked).font(.system(size:16)).lineSpacing(6).textSelection(.enabled).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// The result, set for easy reading: larger type, open line spacing, paragraphs and bullets apart.
/// All in the regular weight: no bold.
struct TextActionResult:View {
    let text:String
    /// The original text beside a translation: a softer color.
    var quiet=false
    /// The first paragraph is the main point: larger, with a line below it.
    var leads=false
    private var blocks:[String] {
        text.components(separatedBy:"\n").map { Substring($0.trimmingCharacters(in:.whitespaces)) }.split(whereSeparator:\.isEmpty).flatMap { lines -> [String] in
            // A run of bullets becomes one block per bullet; other lines of a paragraph stay together.
            lines.allSatisfy(Self.isBullet) ? lines.map { String($0) }:[lines.map { String($0) }.joined(separator:"\n")]
        }
    }
    static func isBullet(_ line:Substring)->Bool { line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ") }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            ForEach(Array(blocks.enumerated()),id:\.offset) { index,block in
                if leads,index == 0,!Self.isBullet(Substring(block)) {
                    Text(verbatim:block).font(.system(size:19)).lineSpacing(6)
                    if blocks.count>1 { Divider().padding(.vertical,4) }
                } else if Self.isBullet(Substring(block)) {
                    HStack(alignment:.firstTextBaseline,spacing:10) {
                        Circle().fill(Color.nar).frame(width:6,height:6).alignmentGuide(.firstTextBaseline) { $0[.bottom]-1 }
                        Text(verbatim:String(block.dropFirst(2))).font(.system(size:16)).lineSpacing(5)
                    }
                } else {
                    Text(verbatim:block).font(.system(size:16)).lineSpacing(6)
                }
            }
        }
        .foregroundStyle(quiet ? .secondary:.primary).textSelection(.enabled).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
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
        panel=ToolPanel(contentRect:NSRect(origin:.zero,size:Self.size(for:action,text:text)),styleMask:[.borderless,.closable,.resizable],backing:.buffered,defer:false)
        super.init()
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true;panel.isFloatingPanel=true;panel.level = .floating
        panel.hidesOnDeactivate=false;panel.isReleasedWhenClosed=false;panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.title=L10n.text(action.title);panel.delegate=self
        let hosting=NSHostingView(rootView:TextActionView(model:model).narLanguage())
        hosting.wantsLayer=true;hosting.layer?.cornerRadius=24;hosting.layer?.masksToBounds=true;panel.contentView=hosting
        panel.minSize=NSSize(width:action == .translate ? 680:520,height:360)
        let pointer=NSEvent.mouseLocation,visible=(NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let size=panel.frame.size
        panel.setFrameOrigin(NSPoint(x:max(visible.minX,min(visible.maxX-size.width,pointer.x-size.width/2)),y:max(visible.minY,min(visible.maxY-size.height,pointer.y-size.height-20))))
    }
    /// Short text gets a small window and long text a tall one, so there is little empty room or scrolling.
    static func size(for action:TextAction,text:String)->NSSize {
        let perLine=action == .translate ? 42:68
        let lines=text.components(separatedBy:"\n").reduce(0) { $0+max(1,($1.count+perLine-1)/perLine) }
        let room=(NSScreen.main?.visibleFrame.height ?? 900)*0.8
        // A summary is short, however long the text is.
        let height=action == .summarize ? 440:min(max(CGFloat(lines)*26+(action == .translate || action == .correct ? 270:230),action == .simplify ? 440:action == .correct ? 400:360),680)
        return NSSize(width:action == .translate ? 820:640,height:min(height,room))
    }
    static func show(text:String,action:TextAction) {
        let window=TextActionWindow(text:text,action:action)
        open.append(window)
        window.panel.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        window.model.start()
    }
    func windowWillClose(_ notification:Notification) { model.cancel();Self.open.removeAll { $0 === self } }
}
