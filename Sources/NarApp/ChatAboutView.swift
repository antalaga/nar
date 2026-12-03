import SwiftUI
import AppKit
import NarCore

/// One Chat About This conversation. Nothing is saved: closing the window ends it.
@MainActor final class ChatAboutModel:ObservableObject {
    struct Entry:Identifiable {
        let id=UUID()
        var role:AIChatMessage.Role
        var raw=""
        var shown=""
        var actions:[AIActionSuggestion]=[]
        var results:[String:ActionResult]=[:]
        var failure:String?
        var greeting=false
        var finished=false
    }
    enum ActionResult:Equatable { case done(String),failed(String) }

    let inputs:[URL]
    private weak var state:AppState?
    let openSettings:()->Void
    @Published private(set) var entries:[Entry]=[]
    @Published private(set) var context:AIFileContext?
    @Published private(set) var reading=false
    @Published private(set) var streaming=false
    @Published var draft=""
    private var files:[String:URL]=[:]
    /// The model settings the context was read for: pictures or not, and the text budget.
    private var contextShape:(vision:Bool,budget:Int)?
    private var reply:Task<Void,Never>?
    private let store=AIConnectionStore.shared

    init(inputs:[URL],state:AppState,openSettings:@escaping()->Void) {
        self.inputs=inputs;self.state=state;self.openSettings=openSettings
        entries=[Entry(role:.assistant,raw:Self.greeting(for:inputs),shown:Self.greeting(for:inputs),greeting:true,finished:true)]
    }

    var title:String { inputs.count == 1 ? inputs[0].lastPathComponent:"\(inputs.count) items" }
    var started:Bool { entries.contains { $0.role == .user } }

    /// The first line changes with what was chosen.
    static func greeting(for urls:[URL]) -> String {
        guard urls.count == 1 else { return "What would you like to know about these **\(urls.count) items**?" }
        let name="**\(urls[0].lastPathComponent)**"
        if AIFileContextBuilder.isFolder(urls[0]) { return "What would you like to know about the folder \(name)?" }
        return "What would you like to know about \(name)?"
    }

    /// Reads the items for the model in use. Before the first question, a model change reads them again.
    func prepare() async {
        guard let connection=store.activeConnection() else { return }
        let shape=Self.shape(for:connection)
        if let current=contextShape,current.vision == shape.vision,current.budget == shape.budget { return }
        if started,context != nil { return }
        reading=true
        let built=await AIFileContextBuilder.build(inputs,budget:shape.budget,images:shape.vision)
        context=built;files=built.files;contextShape=shape;reading=false
    }

    /// Up to half of the model's context window for the files, at about four characters a token.
    /// Ollama runs with a small window unless set up otherwise, so Nar stays small there.
    static func shape(for connection:AIConnection) -> (vision:Bool,budget:Int) {
        let tokens=connection.kind == .ollama ? 8_000:(connection.model.contextLength ?? 32_000)
        return (connection.model.vision,min(400_000,max(12_000,tokens*2)))
    }

    func send() {
        let question=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !question.isEmpty,!streaming,let connection=store.activeConnection() else { return }
        guard Self.confirmCloud(connection) else { return }
        draft=""
        entries.append(Entry(role:.user,raw:question,shown:question,finished:true))
        entries.append(Entry(role:.assistant))
        let index=entries.count-1
        streaming=true
        reply=Task { [weak self] in
            guard let self else { return }
            await self.prepare()
            guard let context=self.context else { self.streaming=false;return }
            let messages=self.history(context:context,vision:connection.model.vision)
            do {
                for try await piece in AIChat.stream(connection,system:self.systemPrompt(context:context),messages:messages) {
                    self.entries[index].raw+=piece
                    let split=AIActionParser.split(self.entries[index].raw)
                    self.entries[index].shown=split.text;self.entries[index].actions=split.actions
                }
                if self.entries[index].raw.isEmpty { self.entries[index].failure=L10n.text("The model sent an empty answer.") }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.entries[index].failure=error.localizedDescription }
            }
            self.entries[index].finished=true
            self.streaming=false
        }
    }

    func stop() { reply?.cancel();reply=nil;streaming=false;if let last=entries.indices.last { entries[last].finished=true } }

    /// The first question carries what Nar read. Failed answers are left out.
    private func history(context:AIFileContext,vision:Bool) -> [AIChatMessage] {
        var messages:[AIChatMessage]=[]
        var first=true
        for entry in entries where !entry.greeting {
            if entry.role == .user {
                if first {
                    first=false
                    let text="Here is what Nar read from the selected items.\n\n"+context.text+"\n\n---\nMy question: "+entry.raw
                    messages.append(AIChatMessage(role:.user,text:text,images:vision ? context.images:[]))
                } else { messages.append(AIChatMessage(role:.user,text:entry.raw)) }
            } else if entry.failure == nil,!entry.raw.isEmpty {
                messages.append(AIChatMessage(role:.assistant,text:entry.raw))
            } else if entry.failure != nil,messages.last?.role == .user {
                // Keep turns alternating: drop the question whose answer failed.
                if messages.count>1 { messages.removeLast() }
            }
        }
        return messages
    }

    private func systemPrompt(context:AIFileContext) -> String {
        var lines=[
            "You are the assistant in Nar, a Mac app that converts and edits files. The user chose \(context.title) and wants to talk about it. What Nar could read is in the user's first message.",
            "Answer in the language the user writes in. Be clear, specific and brief. Talk about these items; do not invent content that was not included. If something was left out (for example sound, or text Nar could not read), say so plainly.",
            "",
            "You can suggest Nar actions. Nar shows each as a button, and nothing happens until the user clicks it. Suggest one only when it clearly helps or the user asks. Put each suggestion on its own line in exactly this form:",
            #"<nar-action>{"action":"convert","format":"pdf","files":["Report.docx"]}</nar-action>"#,
            "Actions:",
            "- convert: needs \"format\". Only formats listed below.",
            "- tool: needs \"tool\" (a tool id listed below). It opens that tool's window.",
            "- rename: needs one file in \"files\" and \"name\" (the new name, with its extension).",
            "- reveal (show in Finder), copyPath, float (put on the Float shelf), move (choose a folder), airDrop, terminal (open the folder in Terminal): need only \"files\".",
            "\"files\" uses the names exactly as Nar listed them. Leave it out to mean all chosen items. Never put suggestions inside code blocks.",
            "",
            "What Nar can do with each item:"
        ]
        let candidates=inputs+files.filter { !inputs.contains($0.value) }.sorted { $0.key<$1.key }.map(\.value).prefix(max(0,30-inputs.count))
        let names=Dictionary(files.map { ($0.value,$0.key) },uniquingKeysWith:{ first,_ in first })
        for url in candidates {
            let name=names[url] ?? url.lastPathComponent
            let formats=FeatureCatalog.formats(for:[url])
            let tools=FeatureCatalog.tools(for:[url])
            var parts:[String]=[]
            if !formats.isEmpty { parts.append("convert to "+formats.joined(separator:", ")) }
            if !tools.isEmpty { parts.append("tools: "+tools.map { "\($0.rawValue) (\(FeatureCatalog.toolNames[$0] ?? $0.title))" }.joined(separator:", ")) }
            lines.append("- \(name): "+(parts.isEmpty ? "rename and file actions only":parts.joined(separator:"; ")))
        }
        if inputs.count>1 {
            let formats=FeatureCatalog.formats(for:inputs),tools=FeatureCatalog.tools(for:inputs)
            if !formats.isEmpty || !tools.isEmpty { lines.append("- All chosen items together: "+[formats.isEmpty ? nil:"convert to "+formats.joined(separator:", "),tools.isEmpty ? nil:"tools: "+tools.map(\.rawValue).joined(separator:", ")].compactMap { $0 }.joined(separator:"; ")) }
        }
        return lines.joined(separator:"\n")
    }

    /// Before content goes to a cloud service for the first time, Nar says so once for that service.
    static func confirmCloud(_ connection:AIConnection) -> Bool {
        guard !connection.kind.isPrivate(baseURL:connection.baseURL) else { return true }
        let key="aiCloudNoticeAccepted"
        var accepted=Set(UserDefaults.standard.stringArray(forKey:key) ?? [])
        guard !accepted.contains(connection.kind.rawValue) else { return true }
        let alert=NSAlert()
        alert.messageText=L10n.text("Send this content to \(connection.kind.title)?")
        alert.informativeText=L10n.text("To answer, Nar sends the text and pictures it read from the chosen items to \(connection.kind.title). Nar asks only once for each service. A service on this Mac, such as Ollama, keeps everything local.")
        alert.addButton(withTitle:L10n.text("Send"));alert.addButton(withTitle:L10n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        accepted.insert(connection.kind.rawValue);UserDefaults.standard.set(Array(accepted),forKey:key)
        return true
    }

    // MARK: Suggested actions

    func label(_ action:AIActionSuggestion) -> (title:String,symbol:String) {
        let target:String
        if action.files.count == 1 { target=(action.files[0] as NSString).lastPathComponent }
        else if action.files.count>1 { target="\(action.files.count) files" }
        else { target=title }
        switch action.kind {
        case .convert:return ("Convert \(target) to \((action.format ?? "").uppercased())","arrow.triangle.2.circlepath")
        case .tool:
            let tool=action.tool!
            return ("\(FeatureCatalog.toolNames[tool] ?? tool.title): \(target)",FeatureCatalog.toolSymbols[tool] ?? "wrench.and.screwdriver")
        case .rename:return ("Rename \(target) to \(action.name ?? "")","pencil")
        case .reveal:return ("Show \(target) in Finder","magnifyingglass")
        case .copyPath:return ("Copy the path of \(target)","link")
        case .float:return ("Put \(target) on Float","rectangle.on.rectangle")
        case .move:return ("Move \(target)…","folder")
        case .airDrop:return ("Send \(target) with AirDrop","dot.radiowaves.left.and.right")
        case .terminal:return ("Open \(target) in Terminal","terminal")
        }
    }

    func run(_ action:AIActionSuggestion,in entryID:UUID) {
        guard let index=entries.firstIndex(where:{$0.id == entryID}) else { return }
        let result=perform(action)
        entries[index].results[action.id]=result
    }

    private func resolve(_ names:[String]) -> Result<[URL],AIActionFailure> {
        guard !names.isEmpty else { return .success(inputs) }
        var urls:[URL]=[]
        for name in names {
            if let url=files[name] { urls.append(url);continue }
            let matches=files.filter { ($0.key as NSString).lastPathComponent == (name as NSString).lastPathComponent }
            guard matches.count == 1,let url=matches.first?.value else { return .failure(AIActionFailure(message:"Nar could not find “\(name)”.")) }
            urls.append(url)
        }
        return .success(urls)
    }

    private func perform(_ action:AIActionSuggestion) -> ActionResult {
        guard let state else { return .failed("Nar is not ready.") }
        let urls:[URL]
        switch resolve(action.files) {
        case .success(let found):urls=found
        case .failure(let failure):return .failed(L10n.text(failure.message))
        }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath:$0.path) }) else { return .failed(L10n.text("The file is no longer there.")) }
        if [.convert,.tool].contains(action.kind),state.working { return .failed(L10n.text("Wait until the current job is done.")) }
        switch action.kind {
        case .convert:
            guard let format=action.format,FeatureCatalog.formats(for:urls).contains(format) else { return .failed(L10n.text("Nar cannot convert these files to \((action.format ?? "").uppercased())."))}
            state.inputs=urls;state.select(.convert(format))
            return .done(L10n.text("Started"))
        case .tool:
            guard let tool=action.tool,FeatureCatalog.tools(for:urls).contains(tool) else { return .failed(L10n.text("This tool does not work with these files.")) }
            state.inputs=urls;state.select(.tool(tool))
            return .done(L10n.text("Opened"))
        case .rename:
            guard urls.count == 1,let name=action.name else { return .failed(L10n.text("Choose one file to rename.")) }
            switch state.rename(urls[0],to:name) {
            case .success(let renamed):
                for (key,value) in files where value == urls[0] { files[key]=renamed }
                files[renamed.lastPathComponent]=renamed
                return .done(L10n.text("Renamed"))
            case .failure(let failure):return .failed(failure.message)
            }
        case .reveal:
            NSWorkspace.shared.activateFileViewerSelecting(urls);return .done(L10n.text("Shown"))
        case .copyPath:state.perform(.copyPath,urls:urls);return .done(L10n.text("Copied"))
        case .float:state.perform(.float,urls:urls);return .done(L10n.text("Added"))
        case .move:state.perform(.move,urls:urls);return .done(L10n.text("Done"))
        case .airDrop:state.perform(.airDrop,urls:urls);return .done(L10n.text("Opened"))
        case .terminal:state.perform(.terminal,urls:urls);return .done(L10n.text("Opened"))
        }
    }
}

struct AIActionFailure:Error { let message:String }

extension AppState {
    /// Renames in place. Undo in the toast puts the old name back.
    func rename(_ url:URL,to proposed:String) -> Result<URL,AIActionFailure> {
        guard let name=AIActionParser.renamedName(proposed,original:url) else { return .failure(AIActionFailure(message:L10n.text("“\(proposed)” is not a valid file name."))) }
        let target=url.deletingLastPathComponent().appendingPathComponent(name)
        if target.path == url.path { return .success(url) }
        let caseOnly=target.path.lowercased() == url.path.lowercased()
        if !caseOnly,FileManager.default.fileExists(atPath:target.path) { return .failure(AIActionFailure(message:L10n.text("A file named “\(name)” is already there."))) }
        do { try FileManager.default.moveItem(at:url,to:target) } catch { return .failure(AIActionFailure(message:error.localizedDescription)) }
        if !working { inputs=inputs.map { $0 == url ? target:$0 } }
        var notice=SuccessNotice(title:"Renamed.",detail:name,files:[target],detailIsFileName:true)
        notice.undo={ [weak self] in
            do { try FileManager.default.moveItem(at:target,to:url);self?.reportSuccess(SuccessNotice(title:"Name restored.",detail:url.lastPathComponent,files:[url],detailIsFileName:true)) }
            catch { self?.error=error.localizedDescription }
        }
        reportSuccess(notice)
        return .success(target)
    }
}

struct ChatAboutView:View {
    @StateObject var model:ChatAboutModel
    @ObservedObject private var store=AIConnectionStore.shared
    @FocusState private var composerFocused:Bool
    var body:some View {
        VStack(spacing:0) {
            header
            Divider().opacity(0.5)
            if store.isReady { conversation } else { setup }
            if store.isReady { composer }
        }
        .background(NarPalette.canvas)
        .buttonStyle(NarButtonStyle())
        .task(id:store.activeConnection()?.model.id) { await model.prepare() }
        .onAppear { composerFocused=true }
    }

    private var header:some View {
        HStack(spacing:12) {
            Image(systemName:symbol).font(.system(size:18,weight:.semibold)).foregroundStyle(Color.nar)
                .frame(width:36,height:36).background(Color.nar.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            Text(model.title).font(.system(size:15,weight:.bold,design:.rounded)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength:8)
            if model.reading { ProgressView().controlSize(.small).help(L10n.text("Reading")) }
            else if let context=model.context,!(context.notes.isEmpty && !context.truncated) {
                // What Nar left out, on hover only.
                let notes=Array(Set(context.notes)).sorted()+(context.truncated ? ["Some content was too long, so Nar sent only its first part."]:[])
                Image(systemName:"info.circle").foregroundStyle(.secondary).help(notes.map(L10n.text).joined(separator:"\n")).accessibilityLabel(notes.map(L10n.text).joined(separator:" "))
            }
            if store.isReady { modelMenu }
        }
        .padding(.horizontal,18).padding(.top,30).padding(.bottom,12)
    }
    private var symbol:String {
        guard model.inputs.count == 1 else { return "square.stack.3d.up" }
        if AIFileContextBuilder.isFolder(model.inputs[0]) { return "folder" }
        switch FileCategory.detect(model.inputs[0]) {
        case .image:return "photo";case .video:return "film";case .audio:return "waveform";case .pdf,.document,.ebook:return "doc.text"
        case .spreadsheet:return "tablecells";case .presentation:return "rectangle.on.rectangle.angled";case .archive:return "archivebox";default:return "doc"
        }
    }
    private var modelMenu:some View {
        Menu {
            ForEach(AIProviderKind.allCases.filter { store.isConnected($0) }) { kind in
                Button { store.activate(kind) } label:{
                    if store.activeKind == kind { Label("\(kind.title) · \(store.configs[kind]?.model?.name ?? "")",systemImage:"checkmark") }
                    else { Text("\(kind.title) · \(store.configs[kind]?.model?.name ?? "")") }
                }
            }
            Divider()
            Button(L10n.text("AI Connection Settings…")) { model.openSettings() }
        } label:{
            HStack(spacing:5) {
                Image(systemName:"cpu")
                Text(store.activeConnection()?.model.name ?? "").lineLimit(1)
            }.font(.system(size:11,weight:.medium))
        }.menuStyle(.borderlessButton).fixedSize().help(L10n.text("Model in use"))
    }

    private var setup:some View {
        VStack(spacing:14) {
            Spacer()
            Image(systemName:"bubble.left.and.text.bubble.right").font(.system(size:40)).foregroundStyle(Color.nar)
            LText("Connect an AI service").font(.system(size:17,weight:.bold,design:.rounded))
            Button("Open AI Connection") { model.openSettings() }.buttonStyle(NarButtonStyle(.primary))
            Spacer()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(24)
    }

    private var conversation:some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    ForEach(model.entries) { entry in EntryView(entry:entry,model:model).id(entry.id) }
                    Color.clear.frame(height:1).id("end")
                }.padding(18)
            }
            .onChange(of:model.entries.last?.raw) { _ in proxy.scrollTo("end",anchor:.bottom) }
            .onChange(of:model.entries.count) { _ in withAnimation(.easeOut(duration:0.2)) { proxy.scrollTo("end",anchor:.bottom) } }
        }
    }

    private var composer:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.bottom,spacing:10) {
                TextField(L10n.text("Ask anything…"),text:$model.draft,axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($composerFocused)
                    .onSubmit { model.send() }
                    .padding(.horizontal,12).padding(.vertical,9)
                    .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(composerFocused ? Color.nar.opacity(0.5):NarPalette.border,lineWidth:1))
                if model.streaming {
                    Button { model.stop() } label:{ Image(systemName:"stop.circle.fill").font(.system(size:26)) }.buttonStyle(.plain).foregroundStyle(Color.nar).help(L10n.text("Stop"))
                } else {
                    Button { model.send() } label:{ Image(systemName:"arrow.up.circle.fill").font(.system(size:26)) }.buttonStyle(.plain).foregroundStyle(Color.nar)
                        .disabled(model.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).keyboardShortcut(.return,modifiers:.command).help(L10n.text("Send"))
                }
            }
        }.padding(.horizontal,18).padding(.bottom,16).padding(.top,8)
    }
}

private struct EntryView:View {
    let entry:ChatAboutModel.Entry
    @ObservedObject var model:ChatAboutModel
    var body:some View {
        if entry.role == .user {
            HStack { Spacer(minLength:60);bubble.background(Color.nar.opacity(0.13),in:RoundedRectangle(cornerRadius:14,style:.continuous)) }
        } else {
            VStack(alignment:.leading,spacing:8) {
                HStack { bubble.background(NarPalette.surface,in:RoundedRectangle(cornerRadius:14,style:.continuous)).overlay(RoundedRectangle(cornerRadius:14,style:.continuous).strokeBorder(NarPalette.border));Spacer(minLength:40) }
                if let failure=entry.failure {
                    Label { Text(failure).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red)
                }
                if entry.finished,!entry.actions.isEmpty {
                    VStack(alignment:.leading,spacing:6) {
                        ForEach(entry.actions) { action in actionButton(action) }
                    }
                }
            }
        }
    }
    @ViewBuilder private var bubble:some View {
        Group {
            if entry.raw.isEmpty,!entry.finished {
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("Thinking"))
            } else {
                Text(Self.markdown(entry.shown)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }
        .font(.system(size:13)).padding(.horizontal,13).padding(.vertical,10)
        .contextMenu { Button(L10n.text("Copy")) { NSPasteboard.general.clearContents();NSPasteboard.general.setString(entry.shown,forType:.string) } }
    }
    @ViewBuilder private func actionButton(_ action:AIActionSuggestion) -> some View {
        let label=model.label(action)
        let result=entry.results[action.id]
        HStack(spacing:8) {
            Button { model.run(action,in:entry.id) } label:{
                Label { Text(L10n.text(label.title)).lineLimit(2) } icon:{ Image(systemName:label.symbol) }
            }.buttonStyle(NarButtonStyle(.secondary,compact:true)).disabled({ if case .done? = result { return true };return false }())
            switch result {
            case .done(let text)?:Label(text,systemImage:"checkmark").font(.caption).foregroundStyle(NarPalette.forest)
            case .failed(let text)?:Text(text).font(.caption).foregroundStyle(.red)
            case nil:EmptyView()
            }
        }
    }
    static func markdown(_ text:String) -> AttributedString {
        (try? AttributedString(markdown:text,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
