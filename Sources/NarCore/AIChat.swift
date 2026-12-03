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

/// Sends a conversation and streams the answer as text pieces.
public enum AIChat {
    static let anthropicVersion="2026-10-21"
    /// Models that accept Anthropic's server-side fallback when their safety check declines a request.
    static let fallbackModels:Set<String>=["claude-fable-5-2","claude-fable-5-1","claude-opus-5-5","claude-opus-5","claude-sonnet-5-5"]

    public enum Event:Equatable { case text(String),done,failure(String) }

    public static func stream(_ connection:AIConnection,system:String,messages:[AIChatMessage],session:URLSession = .shared) -> AsyncThrowingStream<String,Error> {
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
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        switch parse(line:line,anthropic:connection.kind == .anthropic) {
                        case .text(let text)?:continuation.yield(text)
                        case .done?:continuation.finish();return
                        case .failure(let message)?:throw message == AIError.refused.errorDescription ? AIError.refused:AIError.server(message)
                        case nil:break
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }

    /// Builds the HTTP request for the provider's chat format.
    public static func request(_ connection:AIConnection,system:String,messages:[AIChatMessage]) throws -> URLRequest {
        let kind=connection.kind,base=connection.baseURL
        let url:URL
        switch kind {
        case .anthropic:url=base.appendingPathComponent("messages")
        case .gemini:url=base.appendingPathComponent("openai/chat/completions")
        case .ollama:url=base.appendingPathComponent("v1/chat/completions")
        default:url=base.appendingPathComponent("chat/completions")
        }
        var request=URLRequest(url:url,timeoutInterval:kind.isLocal ? 600:180)
        request.httpMethod="POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        AIModelCatalog.authorize(&request,kind:kind,key:connection.key)
        if kind == .openRouter { request.setValue("Nar",forHTTPHeaderField:"X-Title") }
        let body:[String:Any]
        if kind == .anthropic {
            var payload:[String:Any]=[
                "model":connection.model.id,
                "max_tokens":min(connection.model.maxOutput ?? 16_000,64_000),
                "stream":true,
                "system":system,
                "messages":messages.map(anthropicMessage)
            ]
            if fallbackModels.contains(connection.model.id) {
                payload["fallbacks"]="default"
                request.setValue("server-side-fallback-2026-07-01",forHTTPHeaderField:"anthropic-beta")
            }
            body=payload
        } else {
            body=["model":connection.model.id,"stream":true,"messages":[["role":"system","content":system]]+messages.map(openAIMessage)]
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
        content+=message.images.map { ["type":"image_url","image_url":["url":"data:\($0.mediaType);base64,\($0.data.base64EncodedString())"]] }
        return ["role":message.role.rawValue,"content":content]
    }

    /// Reads one line of a server-sent event stream. Returns nil for lines without content.
    public static func parse(line:String,anthropic:Bool) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload=line.dropFirst(5).trimmingCharacters(in:.whitespaces)
        if payload == "[DONE]" { return .done }
        guard let data=payload.data(using:.utf8),let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return nil }
        if let error=object["error"] {
            if let error=error as? [String:Any],let message=error["message"] as? String { return .failure(message) }
            if let message=error as? String { return .failure(message) }
            return .failure("The service reported an error.")
        }
        if anthropic {
            switch object["type"] as? String {
            case "content_block_delta":
                let delta=object["delta"] as? [String:Any]
                if delta?["type"] as? String == "text_delta",let text=delta?["text"] as? String { return .text(text) }
            case "message_delta":
                if (object["delta"] as? [String:Any])?["stop_reason"] as? String == "refusal" { return .failure(AIError.refused.errorDescription!) }
            case "message_stop":
                return .done
            default:break
            }
            return nil
        }
        guard let choice=(object["choices"] as? [[String:Any]])?.first else { return nil }
        if let text=(choice["delta"] as? [String:Any])?["content"] as? String,!text.isEmpty { return .text(text) }
        return nil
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
