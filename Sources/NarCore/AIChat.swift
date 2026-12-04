import Foundation

public struct AIImage:Sendable,Equatable {
    public var name:String
    public var mediaType:String
    public var data:Data
    public init(name:String,mediaType:String="image/jpeg",data:Data) { self.name=name;self.mediaType=mediaType;self.data=data }
}

public struct AIChatMessage:Sendable,Equatable {
    public enum Role:String,Sendable { case user,assistant }
    public var role:Role
    public var text:String
    public var images:[AIImage]
    public init(role:Role,text:String,images:[AIImage]=[]) { self.role=role;self.text=text;self.images=images }
}

/// A web page the model used for its answer.
public struct AISource:Sendable,Hashable,Identifiable {
    public var title:String
    public var url:URL
    public var id:URL { url }
    public init(title:String,url:URL) { self.title=title;self.url=url }
    /// The site name, for a short label.
    public var site:String { (url.host ?? url.absoluteString).replacingOccurrences(of:"^www\\.",with:"",options:.regularExpression) }
}

/// Sends a conversation and streams the answer.
public enum AIChat {
    static let anthropicVersion="2026-10-21"
    /// Models that accept Anthropic's server-side fallback when their safety check declines a request.
    static let fallbackModels:Set<String>=["claude-fable-5-2","claude-fable-5-1","claude-opus-5-5","claude-opus-5","claude-sonnet-5-5"]
    /// Models that take the newer web search tool, which filters results before they reach the model.
    static let filteredSearchModels=["claude-opus-5","claude-fable-5","claude-mythos","claude-opus-4-8","claude-opus-4-7","claude-opus-4-6","claude-sonnet-5","claude-sonnet-4-6"]

    /// The wire format of a request and its event stream.
    public enum Format:Sendable { case chat,anthropic,responses,gemini }
    public static func format(for connection:AIConnection) -> Format {
        switch connection.kind {
        case .anthropic:return .anthropic
        // Only these two need another API to search; without search they use chat completions.
        case .openAI where connection.searchesWeb:return .responses
        case .gemini where connection.searchesWeb:return .gemini
        default:return .chat
        }
    }

    public enum Event:Equatable { case text(String),source(AISource),searching,done,failure(String) }
    /// What the stream gives to the chat.
    public enum Piece:Sendable,Equatable { case text(String),source(AISource),searching }

    public static func stream(_ connection:AIConnection,system:String,messages:[AIChatMessage],session:URLSession = NetworkSession.ephemeral) -> AsyncThrowingStream<Piece,Error> {
        AsyncThrowingStream { continuation in
            let task=Task {
                do {
                    let request=try request(connection,system:system,messages:messages)
                    let (bytes,response)=try await session.bytes(for:request)
                    let status=(response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else {
                        var body=Data()
                        for try await byte in bytes { body.append(byte);if body.count>65_536 { break } }
                        if status == 401 || status == 403 { throw AIError.invalidKey }
                        throw AIError.server(errorMessage(body,status:status))
                    }
                    let format=format(for:connection)
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        for event in parse(line:line,format:format) {
                            switch event {
                            case .text(let text):continuation.yield(.text(text))
                            case .source(let source):continuation.yield(.source(source))
                            case .searching:continuation.yield(.searching)
                            case .done:continuation.finish();return
                            case .failure(let message):throw message == AIError.refused.errorDescription ? AIError.refused:AIError.server(message)
                            }
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }

    /// Builds the HTTP request for the provider's format.
    public static func request(_ connection:AIConnection,system:String,messages:[AIChatMessage]) throws -> URLRequest {
        let kind=connection.kind,base=connection.baseURL,format=format(for:connection)
        let thinking=connection.model.supportsThinking ? connection.thinking:nil
        let url:URL
        switch format {
        case .anthropic:url=base.appendingPathComponent("messages")
        case .responses:url=base.appendingPathComponent("responses")
        case .gemini:
            var components=URLComponents(url:base.appendingPathComponent("models/\(connection.model.id):streamGenerateContent"),resolvingAgainstBaseURL:false)!
            components.queryItems=[URLQueryItem(name:"alt",value:"sse")]
            url=components.url!
        case .chat:
            switch kind {
            case .gemini:url=base.appendingPathComponent("openai/chat/completions")
            case .ollama:url=base.appendingPathComponent("v1/chat/completions")
            default:url=base.appendingPathComponent("chat/completions")
            }
        }
        var request=URLRequest(url:url,timeoutInterval:kind.isLocal ? 600:180)
        request.httpMethod="POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        AIModelCatalog.authorize(&request,kind:kind,key:connection.key)
        if kind == .openRouter { request.setValue("Nar",forHTTPHeaderField:"X-Title") }
        var body:[String:Any]
        switch format {
        case .anthropic:
            body=[
                "model":connection.model.id,
                "max_tokens":min(connection.model.maxOutput ?? 16_000,64_000),
                "stream":true,
                "system":system,
                "messages":messages.map(anthropicMessage)
            ]
            if let thinking { body["output_config"]=["effort":thinking.rawValue] }
            if connection.searchesWeb {
                let filtered=filteredSearchModels.contains { connection.model.id.hasPrefix($0) }
                body["tools"]=[["type":filtered ? "web_search_20260209":"web_search_20250305","name":"web_search","max_uses":5]]
            }
            if fallbackModels.contains(connection.model.id) {
                body["fallbacks"]="default"
                request.setValue("server-side-fallback-2026-07-01",forHTTPHeaderField:"anthropic-beta")
            }
        case .responses:
            body=["model":connection.model.id,"stream":true,"instructions":system,"input":messages.map(responsesMessage),"tools":[["type":"web_search"]]]
            if let thinking { body["reasoning"]=["effort":thinking.rawValue] }
        case .gemini:
            body=["systemInstruction":["parts":[["text":system]]],"contents":messages.map(geminiMessage),"tools":[["google_search":[String:Any]()]]]
        case .chat:
            body=["model":connection.model.id,"stream":true,"messages":[["role":"system","content":system]]+messages.map(openAIMessage)]
            if let thinking {
                switch kind {
                case .openRouter:body["reasoning"]=["effort":thinking.rawValue]
                case .openAI,.gemini:body["reasoning_effort"]=thinking.rawValue
                default:break
                }
            }
            // OpenRouter searches for any model with its web plugin.
            if kind == .openRouter,connection.searchesWeb { body["plugins"]=[["id":"web"]] }
        }
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        return request
    }

    static func anthropicMessage(_ message:AIChatMessage) -> [String:Any] {
        var content:[[String:Any]]=message.images.map { ["type":"image","source":["type":"base64","media_type":$0.mediaType,"data":$0.data.base64EncodedString()]] }
        content.append(["type":"text","text":message.text.isEmpty ? " ":message.text])
        return ["role":message.role.rawValue,"content":content]
    }

    /// Plain text when there are no images: some local servers accept only that.
    static func openAIMessage(_ message:AIChatMessage) -> [String:Any] {
        guard !message.images.isEmpty else { return ["role":message.role.rawValue,"content":message.text] }
        var content:[[String:Any]]=[["type":"text","text":message.text]]
        content+=message.images.map { ["type":"image_url","image_url":["url":dataURL($0)]] }
        return ["role":message.role.rawValue,"content":content]
    }

    static func responsesMessage(_ message:AIChatMessage) -> [String:Any] {
        guard !message.images.isEmpty,message.role == .user else { return ["role":message.role.rawValue,"content":message.text] }
        var content:[[String:Any]]=[["type":"input_text","text":message.text]]
        content+=message.images.map { ["type":"input_image","image_url":dataURL($0)] }
        return ["role":"user","content":content]
    }

    static func geminiMessage(_ message:AIChatMessage) -> [String:Any] {
        var parts:[[String:Any]]=[["text":message.text.isEmpty ? " ":message.text]]
        parts+=message.images.map { ["inline_data":["mime_type":$0.mediaType,"data":$0.data.base64EncodedString()]] }
        return ["role":message.role == .user ? "user":"model","parts":parts]
    }

    static func dataURL(_ image:AIImage) -> String { "data:\(image.mediaType);base64,\(image.data.base64EncodedString())" }

    /// Reads one line of a server-sent event stream. Lines without content give no events.
    public static func parse(line:String,format:Format) -> [Event] {
        guard line.hasPrefix("data:") else { return [] }
        let payload=line.dropFirst(5).trimmingCharacters(in:.whitespaces)
        if payload == "[DONE]" { return [.done] }
        guard let data=payload.data(using:.utf8),let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return [] }
        if let error=object["error"] {
            if let error=error as? [String:Any],let message=error["message"] as? String { return [.failure(message)] }
            if let message=error as? String { return [.failure(message)] }
            return [.failure("The service reported an error.")]
        }
        switch format {
        case .anthropic:return anthropicEvents(object)
        case .responses:return responsesEvents(object)
        case .gemini:return geminiEvents(object)
        case .chat:return chatEvents(object)
        }
    }

    static func anthropicEvents(_ object:[String:Any]) -> [Event] {
        let delta=object["delta"] as? [String:Any]
        switch object["type"] as? String {
        case "content_block_start":
            if (object["content_block"] as? [String:Any])?["type"] as? String == "server_tool_use" { return [.searching] }
        case "content_block_delta":
            switch delta?["type"] as? String {
            case "text_delta":if let text=delta?["text"] as? String { return [.text(text)] }
            case "citations_delta":if let source=source(delta?["citation"]) { return [.source(source)] }
            default:break
            }
        case "message_delta":
            if delta?["stop_reason"] as? String == "refusal" { return [.failure(AIError.refused.errorDescription!)] }
        case "message_stop":return [.done]
        default:break
        }
        return []
    }

    static func responsesEvents(_ object:[String:Any]) -> [Event] {
        switch object["type"] as? String {
        case "response.output_text.delta":if let text=object["delta"] as? String { return [.text(text)] }
        case "response.output_text.annotation.added":if let source=source(object["annotation"]) { return [.source(source)] }
        case "response.web_search_call.in_progress","response.web_search_call.searching":return [.searching]
        case "response.completed","response.incomplete":return [.done]
        case "response.failed":
            let message=((object["response"] as? [String:Any])?["error"] as? [String:Any])?["message"] as? String
            return [.failure(message ?? "The service reported an error.")]
        case "error":return [.failure(object["message"] as? String ?? "The service reported an error.")]
        default:break
        }
        return []
    }

    static func geminiEvents(_ object:[String:Any]) -> [Event] {
        guard let candidate=(object["candidates"] as? [[String:Any]])?.first else { return [] }
        var events:[Event]=[]
        let parts=((candidate["content"] as? [String:Any])?["parts"] as? [[String:Any]]) ?? []
        let text=parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        if !text.isEmpty { events.append(.text(text)) }
        let chunks=((candidate["groundingMetadata"] as? [String:Any])?["groundingChunks"] as? [[String:Any]]) ?? []
        events+=chunks.compactMap { source($0["web"]) }.map(Event.source)
        return events
    }

    static func chatEvents(_ object:[String:Any]) -> [Event] {
        guard let choice=(object["choices"] as? [[String:Any]])?.first else { return [] }
        var events:[Event]=[]
        let delta=(choice["delta"] as? [String:Any]) ?? (choice["message"] as? [String:Any])
        if let text=delta?["content"] as? String,!text.isEmpty { events.append(.text(text)) }
        // OpenRouter's web plugin lists the pages it used as URL citations.
        events+=((delta?["annotations"] as? [[String:Any]]) ?? []).compactMap { source($0["url_citation"] ?? $0) }.map(Event.source)
        return events
    }

    // MARK: Search words

    static let searchWordsPrompt="""
    You write web search queries for a Mac app that answers questions about files. \
    From the file details, the conversation and the last question, write one search query of at most 12 words that finds what the last question needs. \
    Use names, titles, places and terms that are written in the file, its download address or the conversation, not pronouns. \
    Never guess the name of a person or work that is not written there: describe what is visible instead (for example "Turkish actress illustration tea tray bell doodle"), so the search finds it. \
    Write the query in the language that finds the best results. Reply with only the query, no quotes. \
    If the question needs no web search, reply NONE.
    """

    /// Asks the model for search words before a search, so short questions ("who is she?") search for the real subject.
    /// Returns nil when the model says no search is needed. Used for OpenRouter, whose search add-on searches
    /// the last message word for word, and before a Firecrawl search.
    public static func searchWords(_ connection:AIConnection,brief:String,images:[AIImage],session:URLSession = .shared) async throws -> String? {
        let request=try searchWordsRequest(connection,brief:brief,images:images)
        let (data,response)=try await session.data(for:request)
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw AIError.server(errorMessage(data,status:status)) }
        guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw AIError.server("The service sent no search words.") }
        // Chat completions put the text in choices; Anthropic in content blocks.
        let chat=((object["choices"] as? [[String:Any]])?.first?["message"] as? [String:Any])?["content"] as? String
        let blocks=(object["content"] as? [[String:Any]])?.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let content=chat ?? blocks else { throw AIError.server("The service sent no search words.") }
        return cleanSearchWords(content)
    }

    static func searchWordsRequest(_ connection:AIConnection,brief:String,images:[AIImage]) throws -> URLRequest {
        var plain=connection
        plain.webSearch=false;plain.thinking = .low
        var request=try self.request(plain,system:searchWordsPrompt,messages:[AIChatMessage(role:.user,text:brief,images:images)])
        guard var body=try JSONSerialization.jsonObject(with:request.httpBody ?? Data()) as? [String:Any] else { return request }
        body["stream"]=false
        body["max_tokens"]=1_000
        if connection.kind == .openRouter,connection.model.supportsThinking { body["reasoning"]=["effort":"low","exclude":true] }
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        // A slow answer here delays the real answer: after a short wait, Nar searches with the question as it is.
        request.timeoutInterval=12
        return request
    }

    /// One line, no quotes or labels. Nil for NONE or nothing.
    static func cleanSearchWords(_ content:String) -> String? {
        var line=content.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }.first { !$0.isEmpty } ?? ""
        if let colon=line.range(of:#"^(search query|query|search)\s*:\s*"#,options:[.regularExpression,.caseInsensitive]) { line.removeSubrange(colon) }
        line=line.trimmingCharacters(in:CharacterSet(charactersIn:"\"'`“”‘’ "))
        guard !line.isEmpty,line.uppercased() != "NONE",line.uppercased() != "NONE." else { return nil }
        return String(line.prefix(200))
    }

    /// A source from a citation in any provider's shape: url or uri, with an optional title.
    static func source(_ value:Any?) -> AISource? {
        guard let object=value as? [String:Any],
              let raw=(object["url"] as? String) ?? (object["uri"] as? String),
              let url=URL(string:raw),["http","https"].contains(url.scheme ?? "") else { return nil }
        let title=(object["title"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return AISource(title:title.isEmpty ? (url.host ?? raw):title,url:url)
    }

    /// The most useful message in an error body, from any provider's error shape.
    public static func errorMessage(_ body:Data,status:Int) -> String {
        var object=try? JSONSerialization.jsonObject(with:body)
        if let list=object as? [Any] { object=list.first }
        if let root=object as? [String:Any] {
            if let error=root["error"] as? [String:Any],let message=error["message"] as? String,!message.isEmpty { return message }
            if let message=root["error"] as? String,!message.isEmpty { return message }
            if let message=root["message"] as? String,!message.isEmpty { return message }
        }
        let text=String(decoding:body.prefix(400),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix("<") ? "The service answered with error \(status)." : text
    }
}

/// The line where the model lists the web pages it used: <nar-sources>https://… https://…</nar-sources>.
/// Some search add-ons return every result they found; this keeps only the ones the answer used.
public enum AISourceTag {
    static let open="<nar-sources>",close="</nar-sources>"

    /// The text without the tag, and the listed addresses once the tag is complete (nil before that or without a tag).
    /// While an answer streams, a tag that has only started is hidden too.
    public static func split(_ text:String) -> (text:String,used:[String]?) {
        if let start=text.range(of:open) {
            let rest=text[start.upperBound...]
            var used:[String]?
            var after=Substring("")
            if let end=rest.range(of:close) {
                used=rest[..<end.lowerBound].split(whereSeparator:{ $0.isWhitespace || $0 == "," }).map { $0.trimmingCharacters(in:CharacterSet(charactersIn:"<>[]()")) }.filter { !$0.isEmpty }
                after=rest[end.upperBound...]
            }
            let shown=(String(text[..<start.lowerBound])+after).trimmingCharacters(in:.whitespacesAndNewlines)
            return (shown,used)
        }
        if let last=text.lastIndex(of:"<"),open.hasPrefix(text[last...]),text[last...].count>=2 {
            return (String(text[..<last]).trimmingCharacters(in:.whitespacesAndNewlines),nil)
        }
        return (text,nil)
    }

    /// The sources the answer used, by address or, failing that, by site.
    public static func filter(_ sources:[AISource],used:[String]) -> [AISource] {
        func key(_ value:String) -> String { value.lowercased().replacingOccurrences(of:"^https?://(www\\.)?",with:"",options:.regularExpression).trimmingCharacters(in:CharacterSet(charactersIn:"/")) }
        let usedKeys=Set(used.map(key))
        let exact=sources.filter { usedKeys.contains(key($0.url.absoluteString)) }
        if !exact.isEmpty || usedKeys.isEmpty { return exact }
        let sites=Set(used.compactMap { URL(string:$0.hasPrefix("http") ? $0:"https://"+$0)?.host?.lowercased().replacingOccurrences(of:"^www\\.",with:"",options:.regularExpression) })
        return sources.filter { sites.contains($0.site.lowercased()) }
    }
}
