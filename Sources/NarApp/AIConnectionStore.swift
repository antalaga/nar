import SwiftUI
import NarCore

/// One saved AI service. The key is in Nar's key file, not here.
struct AIProviderConfig:Codable,Equatable {
    var kind:AIProviderKind
    var baseURL:String
    var model:AIModel?
    var hasKey=false
}

/// The AI services the user connected, which one is in use, and their model lists.
@MainActor final class AIConnectionStore:ObservableObject {
    static let shared=AIConnectionStore()
    @Published private(set) var configs:[AIProviderKind:AIProviderConfig]=[:]
    @Published private(set) var activeKind:AIProviderKind?
    @Published private(set) var models:[AIProviderKind:[AIModel]]=[:]
    @Published private(set) var loading:Set<AIProviderKind>=[]
    @Published var errors:[AIProviderKind:String]=[:]
    @Published private(set) var running:Set<AIProviderKind>=[]
    private var keys:[AIProviderKind:String]=[:]
    private static let configsKey="aiConnections",activeKey="aiActiveProvider"

    init() {
        if let data=UserDefaults.standard.data(forKey:Self.configsKey),let saved=try? JSONDecoder().decode([AIProviderConfig].self,from:data) {
            configs=Dictionary(saved.map { ($0.kind,$0) },uniquingKeysWith:{ first,_ in first })
        }
        activeKind=UserDefaults.standard.string(forKey:Self.activeKey).flatMap(AIProviderKind.init(rawValue:)).flatMap { configs[$0]?.model == nil ? nil:$0 }
    }

    var isReady:Bool { activeConnection() != nil }
    /// A service is set up and in use. Does not read the key file, so the wheel can ask it on every show.
    var hasActiveService:Bool {
        guard let kind=activeKind,let config=configs[kind],config.model != nil else { return false }
        return !kind.needsKey || config.hasKey
    }
    func isConnected(_ kind:AIProviderKind) -> Bool { configs[kind]?.model != nil }
    func baseURL(_ kind:AIProviderKind) -> String { configs[kind]?.baseURL ?? kind.defaultBaseURL }

    /// Reads the key once per session; later reads come from memory.
    func key(_ kind:AIProviderKind) -> String? {
        if let key=keys[kind] { return key }
        guard configs[kind]?.hasKey == true,let key=AIKeyStore.key(for:kind.rawValue) else { return nil }
        keys[kind]=key;return key
    }

    /// The service, model and key Chat About This uses now.
    func activeConnection() -> AIConnection? {
        guard let kind=activeKind,let config=configs[kind],let model=config.model,let url=URL(string:config.baseURL) else { return nil }
        let key=key(kind)
        if kind.needsKey,key == nil { return nil }
        return AIConnection(kind:kind,baseURL:url,key:key,model:model)
    }

    /// Checks the key, loads the models and saves the connection. The first connection is put in use at once.
    func connect(_ kind:AIProviderKind,key rawKey:String?,baseURL rawURL:String) async {
        let key=rawKey?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        var address=rawURL.trimmingCharacters(in:.whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        guard let url=URL(string:address),let scheme=url.scheme?.lowercased(),["http","https"].contains(scheme),url.host != nil else { errors[kind]=AIError.badURL.errorDescription;return }
        guard !loading.contains(kind) else { return }
        loading.insert(kind);errors[kind]=nil
        defer { loading.remove(kind) }
        do {
            let list=try await AIModelCatalog.fetch(kind,baseURL:url,key:key.isEmpty ? nil:key)
            if key.isEmpty { AIKeyStore.remove(for:kind.rawValue);keys[kind]=nil }
            else { try AIKeyStore.save(key,for:kind.rawValue);keys[kind]=key }
            models[kind]=list
            let previous=configs[kind]?.model
            let model=previous.flatMap { old in list.first { $0.id == old.id } } ?? AIModelCatalog.recommended(kind,in:list)
            configs[kind]=AIProviderConfig(kind:kind,baseURL:address,model:model,hasKey:!key.isEmpty)
            if activeKind == nil || configs[activeKind!]?.model == nil { activeKind=kind }
            save()
        } catch {
            errors[kind]=error.localizedDescription
        }
    }

    /// Loads the model list again with the saved key.
    func refresh(_ kind:AIProviderKind) async { await connect(kind,key:key(kind),baseURL:baseURL(kind)) }

    func choose(_ model:AIModel,for kind:AIProviderKind) {
        guard var config=configs[kind] else { return }
        config.model=model;configs[kind]=config;save()
    }

    func activate(_ kind:AIProviderKind) {
        guard isConnected(kind) else { return }
        activeKind=kind;save()
    }

    /// Turns AI off but keeps the saved connections and keys.
    func deactivate() { if activeKind != nil { activeKind=nil;save() } }

    func remove(_ kind:AIProviderKind) {
        AIKeyStore.remove(for:kind.rawValue);keys[kind]=nil
        configs[kind]=nil;models[kind]=nil;errors[kind]=nil
        if activeKind == kind { activeKind=AIProviderKind.allCases.first { isConnected($0) } }
        save()
    }

    func detectLocalServers() async { running=await AIModelCatalog.runningLocalServers() }

    // MARK: Firecrawl web search (optional)

    @Published private(set) var hasFirecrawl=UserDefaults.standard.bool(forKey:"aiFirecrawl")
    @Published private(set) var firecrawlCredits:Int?
    @Published private(set) var firecrawlLoading=false
    @Published var firecrawlError:String?
    private var firecrawlKeyCache:String?

    func firecrawlKey() -> String? {
        if let key=firecrawlKeyCache { return key }
        guard hasFirecrawl,let key=AIKeyStore.key(for:FirecrawlSearch.account) else { return nil }
        firecrawlKeyCache=key;return key
    }

    /// Nar searches with Firecrawl for services that cannot search by themselves.
    func usesFirecrawl(for kind:AIProviderKind) -> Bool { hasFirecrawl && ![.anthropic,.openAI,.gemini].contains(kind) }
    /// The globe button shows when the service in use can search, by itself or with Firecrawl.
    var canSearch:Bool { activeKind.map { $0.supportsWebSearch || usesFirecrawl(for:$0) } ?? false }

    /// Checks the key with Firecrawl, then saves it in Nar's key file.
    func connectFirecrawl(key rawKey:String) async {
        let key=rawKey.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        firecrawlLoading=true;firecrawlError=nil
        defer { firecrawlLoading=false }
        do {
            firecrawlCredits=try await FirecrawlSearch.checkKey(key)
            try AIKeyStore.save(key,for:FirecrawlSearch.account)
            firecrawlKeyCache=key;hasFirecrawl=true
            UserDefaults.standard.set(true,forKey:"aiFirecrawl")
        } catch { firecrawlError=error.localizedDescription }
    }

    /// Shows the credits left. Errors stay quiet here; a search reports them.
    func refreshFirecrawlCredits() async {
        guard let key=firecrawlKey() else { return }
        firecrawlCredits=(try? await FirecrawlSearch.checkKey(key)) ?? firecrawlCredits
    }

    func removeFirecrawl() {
        AIKeyStore.remove(for:FirecrawlSearch.account)
        firecrawlKeyCache=nil;firecrawlCredits=nil;firecrawlError=nil;hasFirecrawl=false
        UserDefaults.standard.set(false,forKey:"aiFirecrawl")
    }

    private func save() {
        let list=AIProviderKind.allCases.compactMap { configs[$0] }
        UserDefaults.standard.set(try? JSONEncoder().encode(list),forKey:Self.configsKey)
        UserDefaults.standard.set(activeKind?.rawValue,forKey:Self.activeKey)
    }
}
