import Foundation

/// A web page Nar found, with the readable text the model gets.
public struct AIWebResult:Sendable,Equatable {
    public var title:String
    public var url:URL
    public var text:String
    public init(title:String,url:URL,text:String) { self.title=title;self.url=url;self.text=text }
    public var source:AISource { AISource(title:title,url:url) }
}

/// Web search through Firecrawl, for services that cannot search by themselves (OpenRouter, Ollama, LM Studio, custom).
/// Optional: it needs the user's Firecrawl key.
public enum FirecrawlSearch {
    static let base=URL(string:"https://api.firecrawl.dev/v2")!
    public static let keyPage=URL(string:"https://www.firecrawl.dev/app/api-keys")!
    /// The account name for the key in Nar's key file.
    public static let account="firecrawl"

    /// Searches and reads the main text of the top pages.
    public static func search(_ query:String,key:String,limit:Int=4,session:URLSession = .shared) async throws -> [AIWebResult] {
        let (data,response)=try await session.data(for:try searchRequest(query,key:key,limit:limit))
        try check(data,response)
        return parseResults(data)
    }

    static func searchRequest(_ query:String,key:String,limit:Int) throws -> URLRequest {
        var request=URLRequest(url:base.appendingPathComponent("search"),timeoutInterval:40)
        request.httpMethod="POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization")
        let body:[String:Any]=[
            "query":query,
            "limit":limit,
            "sources":[["type":"web"]],
            "domainTools":false,
            "timeout":30_000,
            "scrapeOptions":["formats":[["type":"markdown"]],"onlyMainContent":true,"removeBase64Images":true,"blockAds":true,"timeout":15_000]
        ]
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        return request
    }

    /// The pages in a search answer. A page that could not be read keeps its short description.
    public static func parseResults(_ data:Data,maxCharacters:Int=4_000) -> [AIWebResult] {
        guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return [] }
        let container=object["data"]
        let pages=((container as? [String:Any])?["web"] as? [[String:Any]]) ?? (container as? [[String:Any]]) ?? []
        var seen=Set<URL>()
        return pages.compactMap { page in
            let metadata=page["metadata"] as? [String:Any]
            guard let raw=(page["url"] as? String) ?? (metadata?["url"] as? String) ?? (metadata?["sourceURL"] as? String),
                  let url=URL(string:raw),["http","https"].contains(url.scheme ?? ""),seen.insert(url).inserted else { return nil }
            let title=((page["title"] as? String) ?? (metadata?["title"] as? String) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            let markdown=(page["markdown"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            let description=((page["description"] as? String) ?? (metadata?["description"] as? String) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            var text=markdown.isEmpty ? description:markdown
            if text.count>maxCharacters { text=String(text.prefix(maxCharacters))+" […]" }
            return AIWebResult(title:title.isEmpty ? (url.host ?? raw):title,url:url,text:text)
        }
    }

    /// Checks a key. Returns the credits left when Firecrawl says.
    public static func checkKey(_ key:String,session:URLSession = .shared) async throws -> Int? {
        var request=URLRequest(url:base.appendingPathComponent("team/credit-usage"),timeoutInterval:20)
        request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization")
        let (data,response)=try await session.data(for:request)
        try check(data,response)
        return parseCredits(data)
    }

    static func parseCredits(_ data:Data) -> Int? {
        guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return nil }
        let values=(object["data"] as? [String:Any]) ?? object
        for name in ["remainingCredits","remaining_credits","credits"] {
            if let number=values[name] as? NSNumber { return number.intValue }
        }
        return nil
    }

    static func check(_ data:Data,_ response:URLResponse) throws {
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw AIError.invalidKey }
        if status == 402 { throw AIError.server("Firecrawl: no credits left.") }
        guard (200..<300).contains(status) else { throw AIError.server("Firecrawl: "+AIChat.errorMessage(data,status:status)) }
    }

    /// The results as text for the model's instructions, numbered.
    public static func promptText(_ results:[AIWebResult]) -> String {
        results.enumerated().map { index,result in "[\(index+1)] \(result.title)\n\(result.url.absoluteString)\n\(result.text)" }.joined(separator:"\n\n")
    }
}
