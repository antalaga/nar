import Foundation

/// An AI service Nar can talk to. Most speak the OpenAI chat format; Anthropic has its own.
public enum AIProviderKind:String,Codable,CaseIterable,Sendable,Identifiable {
    case openRouter,openAI,anthropic,gemini,ollama,lmStudio,custom
    public var id:String { rawValue }
    public var title:String {
        switch self {
        case .openRouter:return "OpenRouter"
        case .openAI:return "OpenAI"
        case .anthropic:return "Anthropic"
        case .gemini:return "Google Gemini"
        case .ollama:return "Ollama"
        case .lmStudio:return "LM Studio"
        case .custom:return "Custom"
        }
    }
    public var subtitle:String {
        switch self {
        case .openRouter:return "Hundreds of models with one key"
        case .openAI:return "GPT models"
        case .anthropic:return "Claude models"
        case .gemini:return "Gemini models"
        case .ollama:return "Free models on this Mac"
        case .lmStudio:return "Free models on this Mac"
        case .custom:return "Any OpenAI-compatible service"
        }
    }
    public var symbol:String {
        switch self {
        case .openRouter:return "arrow.triangle.branch"
        case .openAI:return "circle.hexagongrid"
        case .anthropic:return "asterisk"
        case .gemini:return "sparkle"
        case .ollama:return "desktopcomputer"
        case .lmStudio:return "laptopcomputer"
        case .custom:return "slider.horizontal.3"
        }
    }
    public var defaultBaseURL:String {
        switch self {
        case .openRouter:return "https://openrouter.ai/api/v1"
        case .openAI:return "https://api.openai.com/v1"
        case .anthropic:return "https://api.anthropic.com/v1"
        case .gemini:return "https://generativelanguage.googleapis.com/v1beta"
        case .ollama:return "http://127.0.0.1:11434"
        case .lmStudio:return "http://127.0.0.1:1234/v1"
        case .custom:return ""
        }
    }
    /// Services that can search the web while they answer. Local servers cannot.
    public var supportsWebSearch:Bool { [.openRouter,.openAI,.anthropic,.gemini].contains(self) }
    /// Cloud services need a key. Local servers do not; a custom service may.
    public var needsKey:Bool { [.openRouter,.openAI,.anthropic,.gemini].contains(self) }
    public var isLocal:Bool { self == .ollama || self == .lmStudio }
    /// A custom service can be on this Mac too, so only a known local server counts as private.
    public func isPrivate(baseURL:URL) -> Bool {
        if isLocal { return true }
        guard self == .custom,let host=baseURL.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }
    public var keyPage:URL? {
        switch self {
        case .openRouter:return URL(string:"https://openrouter.ai/settings/keys")
        case .openAI:return URL(string:"https://platform.openai.com/api-keys")
        case .anthropic:return URL(string:"https://console.anthropic.com/settings/keys")
        case .gemini:return URL(string:"https://aistudio.google.com/apikey")
        case .ollama:return URL(string:"https://ollama.com/download")
        case .lmStudio:return URL(string:"https://lmstudio.ai")
        case .custom:return nil
        }
    }
}

/// One model of a provider, with what Nar needs to choose and use it.
public struct AIModel:Codable,Hashable,Sendable,Identifiable {
    public var id:String
    public var name:String
    /// Context window in tokens.
    public var contextLength:Int?
    /// Largest answer in tokens.
    public var maxOutput:Int?
    /// US dollars per million tokens.
    public var inputPrice:Double?
    public var outputPrice:Double?
    /// The model accepts images.
    public var vision:Bool
    public var created:Date?
    /// The model takes a thinking level. Optional so connections saved before it existed still load.
    public var thinking:Bool?
    public init(id:String,name:String?=nil,contextLength:Int?=nil,maxOutput:Int?=nil,inputPrice:Double?=nil,outputPrice:Double?=nil,vision:Bool=false,created:Date?=nil,thinking:Bool?=nil) {
        self.id=id;self.name=name ?? id;self.contextLength=contextLength;self.maxOutput=maxOutput
        self.inputPrice=inputPrice;self.outputPrice=outputPrice;self.vision=vision;self.created=created;self.thinking=thinking
    }
    public var supportsThinking:Bool { thinking == true }
    public var isFree:Bool { inputPrice == 0 && outputPrice == 0 }
}

/// Everything one chat request needs.
public struct AIConnection:Sendable,Equatable {
    public var kind:AIProviderKind
    public var baseURL:URL
    public var key:String?
    public var model:AIModel
    /// Sent only when the model supports it.
    public var thinking:AIThinkingLevel?
    /// Lets the model search the web. Used only when the service supports it.
    public var webSearch:Bool
    public init(kind:AIProviderKind,baseURL:URL,key:String?,model:AIModel,thinking:AIThinkingLevel?=nil,webSearch:Bool=false) {
        self.kind=kind;self.baseURL=baseURL;self.key=key;self.model=model;self.thinking=thinking;self.webSearch=webSearch
    }
    /// Web search is asked for and the service can do it.
    public var searchesWeb:Bool { webSearch && kind.supportsWebSearch }
}

/// How long the model may think before it answers.
public enum AIThinkingLevel:String,Codable,CaseIterable,Sendable,Identifiable {
    case low,medium,high
    public var id:String { rawValue }
    public var title:String { switch self { case .low:return "Quick";case .medium:return "Normal";case .high:return "Deep" } }
}

public enum AIError:LocalizedError,Equatable {
    case badURL
    case missingKey
    case invalidKey
    case server(String)
    case notRunning(String)
    case noModels
    case refused
    public var errorDescription:String? {
        switch self {
        case .badURL:return "The address is not valid. Use a full address such as https://example.com/v1."
        case .missingKey:return "Paste your API key first."
        case .invalidKey:return "The service did not accept this key. Check it and try again."
        case .server(let message):return message
        case .notRunning(let name):return "\(name) is not running on this Mac. Open it, then try again."
        case .noModels:return "The service did not list any chat models."
        case .refused:return "The model declined to answer this request."
        }
    }
}

/// Reads model lists from each provider and picks a good default.
public enum AIModelCatalog {
    /// Loads the chat models of a provider. A failed request throws with the service's own message.
    public static func fetch(_ kind:AIProviderKind,baseURL:URL,key:String?,session:URLSession = .shared) async throws -> [AIModel] {
        if kind.needsKey,(key ?? "").isEmpty { throw AIError.missingKey }
        var models:[AIModel]
        do {
            switch kind {
            case .openRouter:
                // The model list is public, so check the key on its own first.
                _=try await data(request(kind,url:baseURL.appendingPathComponent("key"),key:key),session:session)
                models=try parseOpenRouter(try await data(request(kind,url:baseURL.appendingPathComponent("models"),key:key),session:session))
            case .openAI:
                models=try parseOpenAI(try await data(request(kind,url:baseURL.appendingPathComponent("models"),key:key),session:session))
            case .anthropic:
                var components=URLComponents(url:baseURL.appendingPathComponent("models"),resolvingAgainstBaseURL:false)
                components?.queryItems=[URLQueryItem(name:"limit",value:"1000")]
                guard let url=components?.url else { throw AIError.badURL }
                models=try parseAnthropic(try await data(request(kind,url:url,key:key),session:session))
            case .gemini:
                var components=URLComponents(url:baseURL.appendingPathComponent("models"),resolvingAgainstBaseURL:false)
                components?.queryItems=[URLQueryItem(name:"pageSize",value:"1000")]
                guard let url=components?.url else { throw AIError.badURL }
                models=try parseGemini(try await data(request(kind,url:url,key:key),session:session))
            case .ollama:
                models=try parseOllamaTags(try await data(request(kind,url:baseURL.appendingPathComponent("api/tags"),key:key),session:session))
                // Ask each model what it can do. They are on this Mac, so this is fast.
                models=await withTaskGroup(of:(Int,AIModel).self) { group in
                    for (index,model) in models.enumerated() {
                        group.addTask {
                            var request=request(kind,url:baseURL.appendingPathComponent("api/show"),key:key)
                            request.httpMethod="POST";request.httpBody=try? JSONSerialization.data(withJSONObject:["model":model.id])
                            guard let body=try? await data(request,session:session) else { return (index,model) }
                            return (index,applyOllamaShow(body,to:model))
                        }
                    }
                    var result=models
                    for await (index,model) in group { result[index]=model }
                    return result
                }
            case .lmStudio:
                let root=baseURL.lastPathComponent == "v1" ? baseURL.deletingLastPathComponent():baseURL
                if let body=try? await data(request(kind,url:root.appendingPathComponent("api/v0/models"),key:key),session:session),let parsed=try? parseLMStudio(body),!parsed.isEmpty { models=parsed }
                else { models=try parseOpenAICompatible(try await data(request(kind,url:baseURL.appendingPathComponent("models"),key:key),session:session)) }
            case .custom:
                models=try parseOpenAICompatible(try await data(request(kind,url:baseURL.appendingPathComponent("models"),key:key),session:session))
            }
        } catch let error as URLError where kind.isLocal && [.cannotConnectToHost,.timedOut,.cannotFindHost,.networkConnectionLost].contains(error.code) {
            throw AIError.notRunning(kind.title)
        }
        guard !models.isEmpty else { throw AIError.noModels }
        return models
    }

    /// Finds local servers that are running now. Takes about a second when none is.
    public static func runningLocalServers(session:URLSession = .shared) async -> Set<AIProviderKind> {
        await withTaskGroup(of:AIProviderKind?.self) { group in
            for kind in [AIProviderKind.ollama,.lmStudio] {
                group.addTask {
                    guard let base=URL(string:kind.defaultBaseURL) else { return nil }
                    var request=URLRequest(url:kind == .ollama ? base.appendingPathComponent("api/tags"):base.appendingPathComponent("models"),timeoutInterval:1.2)
                    request.httpMethod="GET"
                    guard let (_,response)=try? await session.data(for:request),(response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                    return kind
                }
            }
            var found=Set<AIProviderKind>()
            for await kind in group { if let kind { found.insert(kind) } }
            return found
        }
    }

    /// The model Nar picks when the user has not chosen one: a strong, current, general model.
    public static func recommended(_ kind:AIProviderKind,in models:[AIModel]) -> AIModel? {
        // OpenRouter writes versions with dots, Anthropic with dashes; compare both ways.
        func normalized(_ id:String) -> String { id.lowercased().replacingOccurrences(of:".",with:"-") }
        func first(_ ids:[String]) -> AIModel? { for id in ids { if let model=models.first(where:{normalized($0.id) == normalized(id)}) { return model } };return nil }
        func newest(matching pattern:String) -> AIModel? {
            let matches=models.filter { $0.id.range(of:pattern,options:.regularExpression) != nil }
            return matches.max { versionKey($0.id).lexicographicallyPrecedes(versionKey($1.id)) }
        }
        switch kind {
        case .openRouter:
            return first(["anthropic/claude-opus-5.5","anthropic/claude-sonnet-5.5","openai/gpt-5","google/gemini-2.5-flash"])
                ?? newest(matching:#"^anthropic/claude-sonnet-[\d.]+$"#) ?? newest(matching:#"^openai/gpt-\d+(\.\d+)?$"#) ?? models.first
        case .openAI:
            return newest(matching:#"^gpt-\d+(\.\d+)?$"#) ?? first(["gpt-4.1","gpt-4o"]) ?? models.first
        case .anthropic:
            return first(["claude-opus-5-5"]) ?? models.first
        case .gemini:
            return newest(matching:#"^gemini-[\d.]+-flash$"#) ?? newest(matching:#"^gemini-[\d.]+-pro$"#) ?? models.first
        case .ollama,.lmStudio,.custom:
            return models.first
        }
    }

    // MARK: Parsing

    public static func parseOpenRouter(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["data"] as? [[String:Any]] else { throw AIError.server("OpenRouter sent an unexpected model list.") }
        return list.compactMap { item in
            guard let id=item["id"] as? String else { return nil }
            let architecture=item["architecture"] as? [String:Any]
            let inputs=architecture?["input_modalities"] as? [String] ?? []
            let outputs=architecture?["output_modalities"] as? [String] ?? ["text"]
            guard outputs.contains("text") else { return nil }
            let pricing=item["pricing"] as? [String:Any]
            func price(_ key:String) -> Double? {
                let raw=pricing?[key]
                let value=(raw as? String).flatMap(Double.init) ?? (raw as? Double)
                guard let value,value>=0 else { return nil }
                return value*1_000_000
            }
            let top=item["top_provider"] as? [String:Any]
            let parameters=item["supported_parameters"] as? [String] ?? []
            return AIModel(id:id,name:item["name"] as? String,contextLength:int(item["context_length"]),maxOutput:int(top?["max_completion_tokens"]),
                           inputPrice:price("prompt"),outputPrice:price("completion"),vision:inputs.contains("image"),created:int(item["created"]).map { Date(timeIntervalSince1970:TimeInterval($0)) },
                           thinking:parameters.contains("reasoning"))
        }
    }

    /// OpenAI lists every model it has; keep only chat models.
    public static func parseOpenAI(_ data:Data) throws -> [AIModel] {
        let blocked=["embedding","tts","whisper","dall-e","audio","realtime","transcribe","image","moderation","search","instruct","codex","computer-use","deep-research"]
        return try parseOpenAICompatible(data).filter { model in
            let id=model.id.lowercased()
            let chat=id.hasPrefix("gpt-") || id.hasPrefix("chatgpt-") || id.range(of:#"^o\d"#,options:.regularExpression) != nil
            return chat && !blocked.contains { id.contains($0) }
        }.map { model in
            var model=model
            let id=model.id.lowercased()
            model.vision = !id.hasPrefix("gpt-3.5") && !id.hasPrefix("gpt-4-0") && !id.contains("o1-mini") && !id.contains("o3-mini") && id != "gpt-4"
            // Reasoning models take reasoning_effort; the chat variants do not.
            model.thinking=(id.range(of:#"^o\d"#,options:.regularExpression) != nil || id.hasPrefix("gpt-5")) && !id.contains("chat")
            return model
        }.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }

    /// The common /models shape: {"data":[{"id":...}]}.
    public static func parseOpenAICompatible(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["data"] as? [[String:Any]] else { throw AIError.server("The service sent an unexpected model list.") }
        return list.compactMap { item in
            guard let id=item["id"] as? String else { return nil }
            let lower=id.lowercased()
            if lower.contains("embed") { return nil }
            return AIModel(id:id,name:item["name"] as? String,contextLength:int(item["context_length"]) ?? int(item["max_context_length"]),
                           vision:guessVision(lower),created:int(item["created"]).map { Date(timeIntervalSince1970:TimeInterval($0)) })
        }
    }

    public static func parseAnthropic(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["data"] as? [[String:Any]] else { throw AIError.server("Anthropic sent an unexpected model list.") }
        let dates=ISO8601DateFormatter()
        return list.compactMap { item in
            guard let id=item["id"] as? String else { return nil }
            let capabilities=item["capabilities"] as? [String:Any]
            let image=(capabilities?["image_input"] as? [String:Any])?["supported"] as? Bool
            let effort=(capabilities?["effort"] as? [String:Any])?["supported"] as? Bool
            return AIModel(id:id,name:item["display_name"] as? String,contextLength:int(item["max_input_tokens"]),maxOutput:int(item["max_tokens"]),
                           vision:image ?? true,created:(item["created_at"] as? String).flatMap { dates.date(from:$0) },thinking:effort ?? false)
        }
    }

    public static func parseGemini(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["models"] as? [[String:Any]] else { throw AIError.server("Gemini sent an unexpected model list.") }
        return list.compactMap { item in
            guard var id=item["name"] as? String else { return nil }
            if id.hasPrefix("models/") { id=String(id.dropFirst(7)) }
            let methods=item["supportedGenerationMethods"] as? [String] ?? []
            let lower=id.lowercased()
            guard methods.contains("generateContent"),lower.hasPrefix("gemini"),!["embedding","tts","image","live","native-audio"].contains(where:{lower.contains($0)}) else { return nil }
            // Gemini 2.5 and later think, and take reasoning_effort on the OpenAI-compatible endpoint.
            let thinks = !versionKey(id).lexicographicallyPrecedes([2,5,0,0,0])
            return AIModel(id:id,name:item["displayName"] as? String,contextLength:int(item["inputTokenLimit"]),maxOutput:int(item["outputTokenLimit"]),vision:true,thinking:thinks)
        }
    }

    public static func parseOllamaTags(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["models"] as? [[String:Any]] else { throw AIError.server("Ollama sent an unexpected model list.") }
        return list.compactMap { item in
            guard let id=(item["model"] as? String) ?? (item["name"] as? String) else { return nil }
            if id.lowercased().contains("embed") { return nil }
            return AIModel(id:id,name:item["name"] as? String,inputPrice:0,outputPrice:0,vision:guessVision(id.lowercased()))
        }
    }

    /// Adds what /api/show reports: vision support and the context window.
    public static func applyOllamaShow(_ data:Data,to model:AIModel) -> AIModel {
        guard let root=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return model }
        var model=model
        if let capabilities=root["capabilities"] as? [String] {
            model.vision=capabilities.contains("vision")
            if !capabilities.contains("completion") { model.vision=false }
        }
        if let info=root["model_info"] as? [String:Any],let context=info.first(where:{$0.key.hasSuffix(".context_length")}).flatMap({int($0.value)}) { model.contextLength=context }
        return model
    }

    public static func parseLMStudio(_ data:Data) throws -> [AIModel] {
        guard let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],let list=root["data"] as? [[String:Any]] else { throw AIError.server("LM Studio sent an unexpected model list.") }
        return list.compactMap { item in
            guard let id=item["id"] as? String else { return nil }
            let type=item["type"] as? String ?? "llm"
            guard type == "llm" || type == "vlm" else { return nil }
            return AIModel(id:id,contextLength:int(item["loaded_context_length"]) ?? int(item["max_context_length"]),inputPrice:0,outputPrice:0,vision:type == "vlm")
        }
    }

    // MARK: Helpers

    static func request(_ kind:AIProviderKind,url:URL,key:String?) -> URLRequest {
        var request=URLRequest(url:url,timeoutInterval:kind.isLocal ? 8:30)
        authorize(&request,kind:kind,key:key)
        return request
    }

    /// Puts the key where each provider expects it.
    static func authorize(_ request:inout URLRequest,kind:AIProviderKind,key:String?) {
        guard let key,!key.isEmpty else { return }
        switch kind {
        case .anthropic:
            request.setValue(key,forHTTPHeaderField:"x-api-key")
            request.setValue(AIChat.anthropicVersion,forHTTPHeaderField:"anthropic-version")
        case .gemini:
            request.setValue(key,forHTTPHeaderField:"x-goog-api-key")
        default:
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        }
    }

    static func data(_ request:URLRequest,session:URLSession) async throws -> Data {
        let (body,response)=try await session.data(for:request)
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw AIError.invalidKey }
        guard (200..<300).contains(status) else { throw AIError.server(AIChat.errorMessage(body,status:status)) }
        return body
    }

    static func int(_ value:Any?) -> Int? {
        if let value=value as? Int { return value }
        if let value=value as? Double,value.isFinite { return Int(value) }
        if let value=value as? String { return Int(value) }
        return nil
    }

    /// Local and custom models do not say whether they see images; their names usually do.
    static func guessVision(_ id:String) -> Bool {
        ["vision","llava","-vl","vl-","qwen2.5vl","qwen3-vl","gemma3","gemma-3","minicpm-v","moondream","pixtral","llama4","bakllava","granite3.2-vision","mistral-small3"].contains { id.contains($0) }
    }

    /// Orders "gpt-5.1" above "gpt-5" and "gemini-2.5-flash" above "gemini-2.0-flash".
    static func versionKey(_ id:String) -> [Int] {
        let numbers=id.split(whereSeparator:{ !$0.isNumber && $0 != "." }).first { $0.first?.isNumber == true } ?? ""
        return numbers.split(separator:".").compactMap { Int($0) } + [0,0,0]
    }
}
