import SwiftUI
import AppKit
import NarCore

/// How a chat answers: how long the model thinks, and whether it searches the web.
enum ChatMode:String,CaseIterable,Identifiable {
    case quick,normal,deep,webSearch,deepSearch
    var id:String { rawValue }
    var title:String {
        switch self { case .quick:return "Quick";case .normal:return "Normal";case .deep:return "Deep";case .webSearch:return "Web Search";case .deepSearch:return "Deep Search" }
    }
    var thinking:AIThinkingLevel { switch self { case .quick:return .low;case .normal,.webSearch:return .medium;case .deep,.deepSearch:return .high } }
    var searches:Bool { self == .webSearch || self == .deepSearch }
    /// The choices the service and model in use can do. Deep thinking with search shows as Deep Search.
    static func available(thinking:Bool,search:Bool) -> [ChatMode] {
        var modes:[ChatMode]=thinking ? [.quick,.normal]:[.normal]
        if search { modes+=thinking ? [.webSearch,.deepSearch]:[.webSearch] } else if thinking { modes.append(.deep) }
        return modes
    }
}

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
        /// Files the user added with this question, and what Nar read from them.
        var attachments:[URL]=[]
        var attachedText:String?
        var attachedImages:[AIImage]=[]
        /// Web pages the answer used, and whether the model is searching now.
        var sources:[AISource]=[]
        var searching=false
        /// A short note under the answer, such as a failed web search.
        var notice:String?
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
    /// Files added in the composer, sent with the next question.
    @Published private(set) var pending:[URL]=[]
    /// Chosen in the chat header. A chat opens with the last choice without web search (Normal at first):
    /// web search is off until the user picks Web Search or Deep Search in that chat.
    static let modeKey="aiChatMode"
    @Published var mode:ChatMode=ChatAboutModel.startMode {
        didSet { if !mode.searches { UserDefaults.standard.set(mode.rawValue,forKey:Self.modeKey) } }
    }
    var webSearch:Bool { mode.searches }
    /// One setting for every chat, chosen in the chat header; used only when the model supports it.
    var thinking:AIThinkingLevel { mode.thinking }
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

    static var startMode:ChatMode {
        if let saved=UserDefaults.standard.string(forKey:modeKey).flatMap(ChatMode.init(rawValue:)),!saved.searches { return saved }
        // Earlier versions saved only the thinking level.
        switch UserDefaults.standard.string(forKey:"aiThinkingLevel") { case "low":return .quick;case "high":return .deep;default:return .normal }
    }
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

    var canSend:Bool { !streaming && !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    /// The last answer can be asked for again when it is done.
    var canRetry:Bool { !streaming && entries.count>1 && entries.last?.role == .assistant && entries.last?.finished == true }

    func attach(_ urls:[URL]) {
        for url in urls.map(\.standardizedFileURL) where FileManager.default.fileExists(atPath:url.path) && !pending.contains(url) && !inputs.contains(url) {
            pending.append(url)
        }
    }
    func detach(_ url:URL) { pending.removeAll { $0 == url } }

    /// Pictures pasted from the clipboard are saved here and removed when the chat closes.
    private nonisolated let pasteFolder=FileManager.default.temporaryDirectory.appendingPathComponent("Nar Chat \(UUID().uuidString)",isDirectory:true)
    private var pastedPictures=0
    deinit { try? FileManager.default.removeItem(at:pasteFolder) }

    /// Adds copied files or a copied picture (a screenshot, an image from a web page) to the chat.
    /// Returns false when the clipboard holds text, so the message field pastes it as usual.
    func paste(from board:NSPasteboard = .general) -> Bool {
        if let urls=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty {
            attach(urls);return true
        }
        // Office apps also put a picture of copied text on the clipboard: text wins, unless it is only a link.
        let text=board.string(forType:.string)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let onlyLink = !text.contains(where:\.isWhitespace) && (URL(string:text)?.scheme.map { ["http","https"].contains($0) } ?? false)
        guard text.isEmpty || onlyLink,let png=Self.pngData(board) else { return false }
        do {
            try FileManager.default.createDirectory(at:pasteFolder,withIntermediateDirectories:true)
            pastedPictures+=1
            let formatter=DateFormatter();formatter.dateFormat="HH.mm.ss"
            let name=L10n.text("Pasted Image")+" \(formatter.string(from:Date()))"+(pastedPictures>1 ? " \(pastedPictures)":"")+".png"
            let url=pasteFolder.appendingPathComponent(name)
            try png.write(to:url)
            attach([url])
            return true
        } catch { return false }
    }

    static func pngData(_ board:NSPasteboard) -> Data? {
        if let png=board.data(forType:.png) { return png }
        guard let image=NSImage(pasteboard:board),let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff) else { return nil }
        return bitmap.representation(using:.png,properties:[:])
    }

    /// Asks for files to add to the chat.
    func chooseAttachments() {
        let panel=NSOpenPanel()
        panel.allowsMultipleSelection=true;panel.canChooseDirectories=true;panel.canChooseFiles=true
        panel.prompt=L10n.text("Add")
        if panel.runModal() == .OK { attach(panel.urls) }
    }

    func send() {
        let question=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard canSend,var connection=store.activeConnection() else { return }
        connection.thinking=thinking;connection.webSearch=webSearch
        guard Self.confirmCloud(connection) else { return }
        if webSearch,store.usesFirecrawl(for:connection.kind),!Self.confirmFirecrawl() { return }
        draft=""
        entries.append(Entry(role:.user,raw:question,shown:question,finished:true,attachments:pending))
        pending=[]
        answer(connection)
    }

    /// Asks again for the last answer, with the same question.
    func retry() {
        guard canRetry,var connection=store.activeConnection() else { return }
        connection.thinking=thinking;connection.webSearch=webSearch
        entries.removeLast()
        answer(connection)
    }

    /// Starts again with the same items. What Nar read stays.
    func reset() {
        stop()
        entries=[Entry(role:.assistant,raw:Self.greeting(for:inputs),shown:Self.greeting(for:inputs),greeting:true,finished:true)]
        pending=[];files=context?.files ?? [:]
    }

    /// Streams the answer to the last question.
    private func answer(_ connection:AIConnection) {
        var connection=connection
        guard let question=entries.last(where:{ $0.role == .user })?.id else { return }
        let entry=Entry(role:.assistant)
        entries.append(entry)
        streaming=true
        reply=Task { [weak self] in
            guard let self else { return }
            await self.prepare()
            guard let context=self.context else { self.streaming=false;return }
            await self.readAttachments(of:question,for:connection)
            guard !Task.isCancelled else { return }
            // Nar finds the search words first: OpenRouter's add-on searches the last message word for word,
            // and Firecrawl needs a real query. Anthropic, OpenAI and Gemini search by themselves.
            let viaFirecrawl=connection.webSearch && self.store.usesFirecrawl(for:connection.kind)
            var searchWords:String?
            var search:SearchState=connection.searchesWeb ? .native:(self.store.canSearch ? .off:.unavailable)
            if viaFirecrawl || (connection.kind == .openRouter && connection.searchesWeb) {
                self.update(entry.id) { $0.searching=true }
                do {
                    searchWords=try await AIChat.searchWords(connection,brief:self.searchBrief(context:context),images:connection.model.vision ? self.searchImages(context:context):[])
                    if searchWords == nil { connection.webSearch=false;search = .notNeeded;self.update(entry.id) { $0.searching=false } }
                } catch {
                    // Without search words, search with the question as it is.
                    if Task.isCancelled { return }
                    if viaFirecrawl { searchWords=self.entries.last(where:{ $0.role == .user })?.raw }
                }
                if searchWords != nil { search = .plugin }
            }
            if viaFirecrawl {
                // The service itself must not search again.
                connection.webSearch=false
                if let words=searchWords,let key=self.store.firecrawlKey() {
                    do {
                        let results=try await FirecrawlSearch.search(words,key:key)
                        search = .firecrawl(words:words,results:results)
                        self.update(entry.id) { $0.sources=results.map(\.source) }
                    } catch {
                        if Task.isCancelled { return }
                        search = .failed
                        self.update(entry.id) { $0.notice=L10n.text("Web search failed")+": "+error.localizedDescription;$0.searching=false }
                    }
                }
            }
            let pluginWords:String?={ if case .plugin=search { return searchWords };return nil }()
            let messages=self.history(context:context,vision:connection.model.vision,searchWords:pluginWords)
            let system=self.systemPrompt(context:context,connection:connection,search:search)
            do {
                for try await piece in AIChat.stream(connection,system:system,messages:messages) {
                    self.update(entry.id) {
                        switch piece {
                        case .text(let text):
                            $0.searching=false;$0.raw+=text
                            let split=AIActionParser.split(AISourceTag.split($0.raw).text)
                            $0.shown=split.text;$0.actions=split.actions
                        case .source(let source):if !$0.sources.contains(source) { $0.sources.append(source) }
                        case .searching:$0.searching=true
                        }
                    }
                }
                self.update(entry.id) { if $0.raw.isEmpty { $0.failure=L10n.text("The model sent an empty answer.") } }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.update(entry.id) { $0.failure=error.localizedDescription } }
            }
            // Plainly ordered actions run at once; others wait for a click.
            if !Task.isCancelled,let done=self.entries.first(where:{ $0.id == entry.id }),done.failure == nil {
                for action in done.actions where action.now { self.run(action,in:entry.id) }
            }
            self.update(entry.id) {
                $0.finished=true;$0.searching=false
                if let used=AISourceTag.split($0.raw).used { $0.sources=AISourceTag.filter($0.sources,used:used) }
            }
            if !Task.isCancelled { self.streaming=false }
        }
    }

    /// A short summary for the search words step: file details, the start of the content, recent turns and the question.
    private func searchBrief(context:AIFileContext) -> String {
        var parts=["Chosen items: "+context.title,String(context.text.prefix(2_500))]
        for entry in entries where entry.role == .user {
            if let added=entry.attachedText { parts.append("Added later: "+String(added.prefix(800))) }
        }
        let turns=entries.filter { !$0.greeting && !$0.raw.isEmpty }.suffix(7).dropLast()
        if !turns.isEmpty {
            parts.append("Conversation so far:\n"+turns.map { ($0.role == .user ? "User: ":"Assistant: ")+String(AISourceTag.split($0.raw).text.prefix(500)) }.joined(separator:"\n"))
        }
        parts.append("Last question: "+(entries.last(where:{ $0.role == .user })?.raw ?? ""))
        return parts.joined(separator:"\n\n")
    }
    private func searchImages(context:AIFileContext) -> [AIImage] {
        Array(((entries.last(where:{ $0.role == .user })?.attachedImages ?? [])+context.images).prefix(1))
    }

    /// Reads files added with a question once, in a smaller budget than the chosen items.
    private func readAttachments(of id:UUID,for connection:AIConnection) async {
        guard let entry=entries.first(where:{ $0.id == id }),!entry.attachments.isEmpty,entry.attachedText == nil else { return }
        let shape=Self.shape(for:connection)
        let built=await AIFileContextBuilder.build(entry.attachments,budget:shape.budget/2,images:shape.vision,maxImages:4)
        update(id) { $0.attachedText=built.text;$0.attachedImages=built.images }
        for (name,url) in built.files where files[name] == nil { files[name]=url }
    }

    /// A finished exchange, for the UI review screens only.
    func loadSample(attachment:URL) {
        entries+=[
            Entry(role:.user,raw:"What does it show?",shown:"What does it show?",finished:true),
            Entry(role:.assistant,raw:"",shown:"A city skyline at dusk, with a long title in Turkish across the top.\n\n- Size: 1600 × 1000 pixels\n- Main colors: deep blue and orange",finished:true),
            Entry(role:.user,raw:"Does the text file mention the same place?",shown:"Does the text file mention the same place?",finished:true,attachments:[attachment]),
            Entry(role:.assistant,raw:"",shown:"Yes. The text names **Istanbul** twice, in its first and last lines.",finished:true,
                  sources:[AISource(title:"Istanbul",url:URL(string:"https://en.wikipedia.org/wiki/Istanbul")!),AISource(title:"Bosphorus",url:URL(string:"https://www.britannica.com/place/Bosporus")!)])
        ]
        var rename=Entry(role:.assistant,raw:"",shown:"Renaming it to Istanbul skyline.",finished:true)
        let action=AIActionSuggestion(kind:.rename,name:"Istanbul skyline.png",now:true)
        rename.actions=[action];rename.results[action.id] = .done(L10n.text("Renamed to")+" “Istanbul skyline.png”")
        entries+=[Entry(role:.user,raw:"Rename it to Istanbul skyline",shown:"Rename it to Istanbul skyline",finished:true),rename]
        undos[rename.id.uuidString+action.id]=true
        pending=[attachment]
    }

    private func update(_ id:UUID,_ change:(inout Entry)->Void) {
        guard let index=entries.firstIndex(where:{ $0.id == id }) else { return }
        change(&entries[index])
    }

    func stop() { reply?.cancel();reply=nil;streaming=false;if let last=entries.indices.last { entries[last].finished=true } }

    /// The first question carries what Nar read. Failed answers are left out.
    /// With search words, what Nar read goes into the instructions instead, so the last message is short:
    /// a search add-on that searches the last message then searches the right words.
    private func history(context:AIFileContext,vision:Bool,searchWords:String?=nil) -> [AIChatMessage] {
        var messages:[AIChatMessage]=[]
        var first=true
        let lastQuestion=entries.last(where:{ $0.role == .user })?.id
        for entry in entries where !entry.greeting {
            if entry.role == .user {
                var text="My question: "+entry.raw,images:[AIImage]=entry.attachedImages
                if let added=entry.attachedText,searchWords == nil {
                    text="I added these files to the chat. Here is what Nar read from them.\n\n"+added+"\n\n---\n"+text
                }
                if first {
                    first=false
                    if searchWords == nil { text="Here is what Nar read from the selected items.\n\n"+context.text+"\n\n---\n"+text }
                    images=context.images+images
                } else if entry.attachedText == nil || searchWords != nil { text=entry.raw }
                if let searchWords,entry.id == lastQuestion { text="Search words: "+searchWords+"\n\nMy question: "+entry.raw }
                messages.append(AIChatMessage(role:.user,text:text,images:vision ? images:[]))
            } else if entry.failure == nil,!entry.raw.isEmpty {
                messages.append(AIChatMessage(role:.assistant,text:entry.raw))
            } else if entry.failure != nil,messages.last?.role == .user {
                // Keep turns alternating: drop the question whose answer failed.
                if messages.count>1 { messages.removeLast() }
            }
        }
        return messages
    }

    /// How the web was searched for this answer.
    enum SearchState { case unavailable,off,notNeeded,failed,native,plugin,firecrawl(words:String,results:[AIWebResult]) }

    private func systemPrompt(context:AIFileContext,connection:AIConnection,search:SearchState) -> String {
        // With the search add-on, what Nar read moves here so the last message holds only the search words.
        let includeContent:Bool={ if case .plugin=search { return true };return false }()
        let tagRule="Do not list links in the text. After your answer, on a last line of its own, list the addresses of the results you used: <nar-sources>https://… https://…</nar-sources>. Write <nar-sources></nar-sources> when you used none."
        let searchRule:String
        switch search {
        case .native:searchRule="- You can search the web. Search only when the answer needs current facts or facts you do not know. Do not list links: Nar shows the sources under your answer."
        case .plugin:searchRule="- Nar searched the web with the search words in the last message; the results come with it. Use only results that answer the question. "+tagRule
        case .firecrawl(let words,let results):
            searchRule=results.isEmpty ? "- Nar searched the web for “\(words)” and found nothing. Answer from what you know.":"- Nar searched the web for “\(words)”. The results are at the end of these instructions. Use only results that answer the question. "+tagRule
        case .notNeeded:searchRule="- Web search is on, but this question needs none."
        case .failed:searchRule="- Web search failed this time. Answer from what you know."
        case .off:searchRule="- Web search is off. When a question needs the web, answer from your knowledge and add, in a few words, that choosing Web Search at the top of the chat lets you search."
        case .unavailable:searchRule="- You cannot search the web."
        }
        var lines=[
            includeContent
                ? "You answer questions about files in Nar, a Mac app. The user chose \(context.title). What Nar read from it is at the end of these instructions."
                : "You answer questions about files in Nar, a Mac app. The user chose \(context.title). What Nar read from it is in the user's first message.",
            "",
            "How to answer:",
            "- You are an answering machine, not a chatbot. Answer exactly what was asked, in the first sentence, as directly as possible: \"Who is she?\" gets a name; \"When was it made?\" gets a date.",
            "- Short: one or two sentences. Add at most three short bullet points only when they add key facts the user will want (for a person: who they are, known for, years). Go longer only when the user asks for detail.",
            "- When the question asks for a total, a sum, an area or a count, add up the numbers in the file and give the result first: \"About 61 m² inside.\" Then the parts, in one short line. Do the arithmetic yourself; do not hand the question back.",
            "- A plan, drawing, slide or scan keeps its numbers and labels in the picture, and Nar sends the text it read from the pictures. Use those figures and names. Never say the file has no measurements, dimensions or labels when that text is there.",
            "- Do not describe the file or picture unless the user asks for a description. Use clues (visible text, captions, file name, download address, known published images) silently to find the answer; do not narrate them. When the user does ask, describe what is in it (rooms, sections, topics), not its file size or dates.",
            "- Use what Nar read, what the user tells you, your own knowledge and, when it is on, the web. Share knowledge freely; people use this to learn.",
            "- Never present a guess as a fact. When you cannot answer, say so in one sentence with the reason (for example: no name or caption in the file), and stop. Do not fill the answer with description or loosely related results instead.",
            "- Ignore search results that do not answer the question; never summarize them.",
            "- No preamble, no restating the question, no closing offers, no follow-up questions.",
            "- Write in the user's language.",
            "- The user may add more files later. What Nar read from them comes in that message; treat them like the chosen items.",
            "- When Nar read only part of an item, or only fragments, work with what is there. Never say you cannot open a file when any content or fragments are included.",
            searchRule,
            "",
            "Actions:",
            "Nar can act on these items, but never offer or suggest an action on your own. Only when the user asks for something Nar can do, reply with one short sentence and the matching action line.",
            "- When the user's last message plainly orders the action and nothing is unclear (for example \"rename this folder to Photos 2024\", \"delete it\", \"convert it to PDF\"), add \"now\":true. Nar does it at once and shows the result, so write the sentence as it happens, for example \"Renaming it to Photos 2024.\"",
            "- When the user only asks how, asks for advice, or the file, name or format is unclear, leave \"now\" out. Nar shows a button the user clicks to confirm.",
            #"Form: <nar-action>{"action":"convert","format":"pdf","files":["Report.docx"]}</nar-action>"#,
            "- convert: needs \"format\", one of the formats listed below.",
            "- tool: needs \"tool\", a tool id listed below. It opens that tool's window.",
            "- rename: needs \"name\" (the new name). Give one file in \"files\" when several items were chosen.",
            "- delete: moves the items to the Trash. The user can undo it.",
            "- reveal (show in Finder), copyPath, float, move, airDrop, terminal: need only \"files\".",
            "\"files\" uses names exactly as Nar listed them; leave it out for all chosen items. Never put the line in a code block.",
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
        if includeContent {
            lines+=["","What Nar read from the selected items:","",context.text]
            for entry in entries where entry.role == .user {
                if let added=entry.attachedText { lines+=["","Files the user added with the question “\(entry.raw)”:","",added] }
            }
        }
        if case .firecrawl(_,let results)=search,!results.isEmpty { lines+=["","Web results:","",FirecrawlSearch.promptText(results)] }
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

    /// Before the first Firecrawl search, Nar says once that search words go there.
    static func confirmFirecrawl() -> Bool {
        let key="aiCloudNoticeAccepted"
        var accepted=Set(UserDefaults.standard.stringArray(forKey:key) ?? [])
        guard !accepted.contains(FirecrawlSearch.account) else { return true }
        let alert=NSAlert()
        alert.messageText=L10n.text("Search the web with Firecrawl?")
        alert.informativeText=L10n.text("Nar sends short search words, made from your question and the file, to Firecrawl and reads the pages it finds. The files themselves are not sent to Firecrawl. Nar asks only once.")
        alert.addButton(withTitle:L10n.text("Search"));alert.addButton(withTitle:L10n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        accepted.insert(FirecrawlSearch.account);UserDefaults.standard.set(Array(accepted),forKey:key)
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
        case .trash:return ("Move \(target) to the Trash","trash")
        case .reveal:return ("Show \(target) in Finder","magnifyingglass")
        case .copyPath:return ("Copy the path of \(target)","link")
        case .float:return ("Put \(target) on Float","rectangle.on.rectangle")
        case .move:return ("Move \(target)…","folder")
        case .airDrop:return ("Send \(target) with AirDrop","dot.radiowaves.left.and.right")
        case .terminal:return ("Open \(target) in Terminal","terminal")
        }
    }

    /// Undo for actions that changed files, by entry and action.
    @Published private(set) var undos:[String:Bool]=[:]
    private var undoActions:[String:()->ActionResult]=[:]
    func canUndo(_ action:AIActionSuggestion,in entryID:UUID) -> Bool { undos[entryID.uuidString+action.id] == true }

    func run(_ action:AIActionSuggestion,in entryID:UUID) {
        guard entries.contains(where:{ $0.id == entryID }) else { return }
        let (result,undo)=perform(action)
        update(entryID) { $0.results[action.id]=result }
        let key=entryID.uuidString+action.id
        undoActions[key]=undo;undos[key]=undo != nil
    }

    func undo(_ action:AIActionSuggestion,in entryID:UUID) {
        let key=entryID.uuidString+action.id
        guard let undo=undoActions.removeValue(forKey:key) else { return }
        undos[key]=nil
        let result=undo()
        update(entryID) { $0.results[action.id]=result }
    }

    private func resolve(_ names:[String]) -> Result<[URL],AIActionFailure> {
        guard !names.isEmpty else { return .success(inputs.map { url in files.values.contains(url) ? url:(files[url.lastPathComponent] ?? url) }) }
        var urls:[URL]=[]
        for name in names {
            if let url=files[name] { urls.append(url);continue }
            let matches=files.filter { ($0.key as NSString).lastPathComponent == (name as NSString).lastPathComponent }
            guard matches.count == 1,let url=matches.first?.value else { return .failure(AIActionFailure(message:"Nar could not find “\(name)”.")) }
            urls.append(url)
        }
        return .success(urls)
    }

    private func perform(_ action:AIActionSuggestion) -> (ActionResult,(()->ActionResult)?) {
        guard let state else { return (.failed("Nar is not ready."),nil) }
        let urls:[URL]
        switch resolve(action.files) {
        case .success(let found):urls=found
        case .failure(let failure):return (.failed(L10n.text(failure.message)),nil)
        }
        switch action.kind {
        case .rename:
            guard urls.count == 1,let name=action.name else { return (.failed(L10n.text("Choose one file to rename.")),nil) }
            guard FileManager.default.fileExists(atPath:urls[0].path) else { return (.failed(L10n.text("The file is no longer there.")),nil) }
            switch state.rename(urls[0],to:name) {
            case .success(let renamed):
                follow(urls[0],to:renamed)
                return (.done(L10n.text("Renamed to")+" “\(renamed.lastPathComponent)”"),{ [weak self] in
                    guard let self,let state=self.state else { return .failed(L10n.text("Nar is not ready.")) }
                    switch state.rename(renamed,to:urls[0].lastPathComponent) {
                    case .success(let back):self.follow(renamed,to:back);return .done(L10n.text("Name restored"))
                    case .failure(let failure):return .failed(failure.message)
                    }
                })
            case .failure(let failure):return (.failed(failure.message),nil)
            }
        case .trash:
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath:$0.path) }) else { return (.failed(L10n.text("The file is no longer there.")),nil) }
            switch state.moveToTrash(urls) {
            case .success(let moved):
                let title=urls.count == 1 ? "“\(urls[0].lastPathComponent)” "+L10n.text("moved to the Trash"):L10n.text("\(urls.count) items moved to the Trash")
                return (.done(title),{ [weak self] in
                    guard let state=self?.state else { return .failed(L10n.text("Nar is not ready.")) }
                    return state.restoreFromTrash(moved) ? .done(L10n.text("Put back")):.failed(L10n.text("Nar could not put it back. Open the Trash to restore it."))
                })
            case .failure(let failure):return (.failed(failure.message),nil)
            }
        default:return (performOther(action,urls:urls,state:state),nil)
        }
    }

    /// Keeps names Nar listed pointing at a renamed item, so later actions find it.
    private func follow(_ old:URL,to new:URL) {
        for (key,value) in files where value == old { files[key]=new }
        files[new.lastPathComponent]=new
    }

    private func performOther(_ action:AIActionSuggestion,urls:[URL],state:AppState) -> ActionResult {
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
        case .rename,.trash:return .failed("")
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
    /// Moves items to the Trash. Undo in the toast puts them back. Returns each item with its place in the Trash.
    func moveToTrash(_ urls:[URL]) -> Result<[(original:URL,trashed:URL)],AIActionFailure> {
        var moved:[(original:URL,trashed:URL)]=[]
        for url in urls {
            var trashed:NSURL?
            do { try FileManager.default.trashItem(at:url,resultingItemURL:&trashed) }
            catch {
                _=restoreFromTrash(moved)
                return .failure(AIActionFailure(message:error.localizedDescription))
            }
            if let trashed=trashed as URL? { moved.append((url,trashed)) }
        }
        if !working { inputs=inputs.filter { !urls.contains($0) } }
        let title=urls.count == 1 ? "Moved to the Trash.":"\(urls.count) items moved to the Trash."
        var notice=SuccessNotice(title:title,detail:urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) items",files:[],detailIsFileName:urls.count == 1)
        notice.undo={ [weak self] in
            if self?.restoreFromTrash(moved) == true { self?.reportSuccess(SuccessNotice(title:"Put back.",detail:urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) items",files:urls,detailIsFileName:urls.count == 1)) }
            else { self?.error=L10n.text("Nar could not put it back. Open the Trash to restore it.") }
        }
        reportSuccess(notice)
        return .success(moved)
    }

    /// Puts items back where they were, unless something new is there now.
    @discardableResult func restoreFromTrash(_ moved:[(original:URL,trashed:URL)]) -> Bool {
        var all=true
        for item in moved {
            guard !FileManager.default.fileExists(atPath:item.original.path),FileManager.default.fileExists(atPath:item.trashed.path) else { all=false;continue }
            do { try FileManager.default.moveItem(at:item.trashed,to:item.original) } catch { all=false }
        }
        return all
    }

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
        .padding(.horizontal,20).padding(.top,30).padding(.bottom,12)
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
