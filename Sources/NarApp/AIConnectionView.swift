import SwiftUI
import NarCore

/// Settings › AI: services on the left, the chosen one's key and models on the right.
struct AIConnectionSettingsView:View {
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var selected:AIProviderKind = AIConnectionStore.shared.activeKind ?? .openRouter
    @State private var showsFirecrawl=Self.opensFirecrawl
    /// Set only by the UI review screens.
    static var opensFirecrawl=false
    var body:some View {
        ScrollView {
        VStack(alignment:.leading,spacing:18) {
            NarPageHeading(title:"AI",subtitle:"Ask about your files with a service you choose.")
            Label { LText("Keys are saved on this Mac. Each key is sent only to its own service.") } icon:{ Image(systemName:"lock.shield") }
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment:.top,spacing:16) {
                ProviderList(selected:$selected,showsFirecrawl:$showsFirecrawl)
                Group {
                    if showsFirecrawl { FirecrawlDetail() } else { ProviderDetail(kind:selected).id(selected) }
                }.frame(maxWidth:.infinity,alignment:.top)
            }
        }
        .padding(24)
        }
        .task { await store.detectLocalServers() }
    }
}

/// The services, one per row. The dot shows the state: accent in use, green connected, green ring found on this Mac.
private struct ProviderList:View {
    @Binding var selected:AIProviderKind
    @Binding var showsFirecrawl:Bool
    @ObservedObject private var store=AIConnectionStore.shared
    var body:some View {
        VStack(alignment:.leading,spacing:2) {
            ForEach(AIProviderKind.allCases) { kind in
                let isSelected=selected == kind && !showsFirecrawl
                Button { selected=kind;showsFirecrawl=false } label:{
                    HStack(spacing:9) {
                        Image(systemName:kind.symbol).font(.system(size:12.5,weight:.semibold)).foregroundStyle(isSelected ? NarPalette.goldInk:Color.nar).frame(width:18)
                        Text(kind.title).font(.system(size:13,weight:isSelected ? .semibold:.regular)).lineLimit(1)
                        Spacer(minLength:4)
                        dot(kind)
                    }
                    .padding(.horizontal,10).padding(.vertical,8)
                    .background(RoundedRectangle(cornerRadius:9,style:.continuous).fill(isSelected ? Color.nar.opacity(0.14):.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected:[]).accessibilityValue(L10n.text(statusName(kind))).help(L10n.text(statusName(kind)))
            }
            Divider().padding(.vertical,6).padding(.horizontal,4)
            LText("Web search").font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary).padding(.horizontal,10).padding(.bottom,2)
            Button { showsFirecrawl=true } label:{
                HStack(spacing:9) {
                    Image(systemName:"flame").font(.system(size:12.5,weight:.semibold)).foregroundStyle(showsFirecrawl ? NarPalette.goldInk:Color.nar).frame(width:18)
                    Text("Firecrawl").font(.system(size:13,weight:showsFirecrawl ? .semibold:.regular)).lineLimit(1)
                    Spacer(minLength:4)
                    if store.hasFirecrawl { Circle().fill(NarPalette.forest).frame(width:7,height:7) }
                }
                .padding(.horizontal,10).padding(.vertical,8)
                .background(RoundedRectangle(cornerRadius:9,style:.continuous).fill(showsFirecrawl ? Color.nar.opacity(0.14):.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(showsFirecrawl ? .isSelected:[])
            .accessibilityValue(L10n.text(store.hasFirecrawl ? "Connected":"Not set up")).help(L10n.text(store.hasFirecrawl ? "Connected":"Not set up"))
        }
        .padding(6).frame(width:190)
        .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:13,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:13,style:.continuous).strokeBorder(NarPalette.border))
    }
    @ViewBuilder private func dot(_ kind:AIProviderKind) -> some View {
        if store.activeKind == kind,store.isConnected(kind) { Circle().fill(Color.nar).frame(width:7,height:7) }
        else if store.isConnected(kind) { Circle().fill(NarPalette.forest).frame(width:7,height:7) }
        else if store.running.contains(kind) { Circle().strokeBorder(NarPalette.forest,lineWidth:1.5).frame(width:7,height:7) }
    }
    private func statusName(_ kind:AIProviderKind) -> String {
        if store.activeKind == kind,store.isConnected(kind) { return "In use" }
        if store.isConnected(kind) { return "Connected" }
        if store.running.contains(kind) { return "Running on this Mac" }
        return "Not set up"
    }
}

/// Optional web search with the user's Firecrawl key, for services that cannot search by themselves.
private struct FirecrawlDetail:View {
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var key=""
    @State private var editingKey=false
    @State private var confirmRemove=false
    @State private var autoConnect:Task<Void,Never>?
    private var showsKey:Bool { !store.hasFirecrawl || editingKey }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                Text("Firecrawl").font(.system(size:18,weight:.bold,design:.rounded))
                if store.firecrawlLoading { ProgressView().controlSize(.small) }
                Spacer()
                if store.hasFirecrawl {
                    NarPill(title:"Connected",symbol:"checkmark",color:NarPalette.forest)
                    Button(L10n.text("Change Key…")) { editingKey=true;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    Button(L10n.text("Remove…"),role:.destructive) { confirmRemove=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                }
            }
            LText("Web search for OpenRouter, Ollama, LM Studio and Custom.").font(.system(size:12)).foregroundStyle(.secondary)
            if showsKey {
                SecureField(L10n.text("Firecrawl API key"),text:$key).textFieldStyle(.roundedBorder)
                    .onSubmit { connectNow() }
                    .onChange(of:key) { value in
                        autoConnect?.cancel()
                        guard value.trimmingCharacters(in:.whitespacesAndNewlines).count>=20 else { return }
                        autoConnect=Task { try? await Task.sleep(nanoseconds:700_000_000);if !Task.isCancelled { connectNow() } }
                    }
                HStack(spacing:8) {
                    if !store.hasFirecrawl {
                        Link(destination:FirecrawlSearch.keyPage) { Label { LText("Get a Key") } icon:{ Image(systemName:"arrow.up.right") } }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    }
                    Spacer()
                    if store.hasFirecrawl { Button("Cancel") { editingKey=false;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                    Button("Connect") { connectNow() }.buttonStyle(NarButtonStyle(.primary,compact:true))
                        .disabled(key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || store.firecrawlLoading)
                }
            }
            if let error=store.firecrawlError {
                Label { Text(error).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red)
            }
            if store.hasFirecrawl,!editingKey,let credits=store.firecrawlCredits {
                HStack(spacing:8) {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(NarPalette.forest)
                    Text(L10n.text("Credits left")+": "+credits.formatted()).font(.system(size:13,weight:.semibold))
                    Spacer()
                }
                .padding(12).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:11))
            }
            LText("Nar keeps this key in its settings folder on this Mac. Removing the connection deletes it.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        .task { await store.refreshFirecrawlCredits() }
        .confirmationDialog(L10n.text("Remove the Firecrawl connection?"),isPresented:$confirmRemove) {
            Button(L10n.text("Remove"),role:.destructive) { store.removeFirecrawl();key="";editingKey=false }
        }
    }
    private func connectNow() {
        autoConnect?.cancel()
        let value=key
        Task {
            await store.connectFirecrawl(key:value)
            if store.firecrawlError == nil { key="";editingKey=false }
        }
    }
}

private struct ProviderDetail:View {
    let kind:AIProviderKind
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var key=""
    @State private var address=""
    @State private var editingKey=false
    @State private var editingAddress=false
    @State private var confirmRemove=false
    @State private var autoConnect:Task<Void,Never>?
    private var connected:Bool { store.isConnected(kind) }
    private var busy:Bool { store.loading.contains(kind) }
    private var hasAddress:Bool { kind == .custom || kind.isLocal }
    private var asksKey:Bool { kind.needsKey || kind == .custom }
    /// Before the first connection everything needed shows; afterwards only what the user chose to change.
    private var showsKey:Bool { asksKey && (!connected || editingKey) }
    private var showsAddress:Bool { hasAddress && (!connected || editingAddress) }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            header
            if connected {
                VStack(alignment:.leading,spacing:8) {
                    HStack(spacing:10) {
                        Label(L10n.text(asksKey ? "Key saved":"No key needed"),systemImage:asksKey ? "key.fill":"lock.open")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.text("Remove…"),role:.destructive) { confirmRemove=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    }
                    HStack(spacing:6) {
                        Button(L10n.text("Reload Models")) { Task { await store.refresh(kind) } }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(busy)
                        if asksKey { Button(L10n.text("Change Key…")) { editingKey=true;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                        if hasAddress { Button(L10n.text("Change Address…")) { editingAddress=true }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                    }
                }.padding(10).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:10))
            }
            if showsAddress { TextField(kind == .custom ? "https://example.com/v1":kind.defaultBaseURL,text:$address).textFieldStyle(.roundedBorder).onSubmit { connectNow() } }
            if showsKey { keyField }
            if showsAddress || showsKey || (!connected && !asksKey) {
                HStack(spacing:8) {
                    if let page=kind.keyPage,!connected {
                        Link(destination:page) { Label { LText(kind.isLocal ? "Download":"Get a Key") } icon:{ Image(systemName:"arrow.up.right") } }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    }
                    Spacer()
                    if connected { Button("Cancel") { editingKey=false;editingAddress=false;key="";address=store.baseURL(kind) }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                    Button("Connect") { connectNow() }.buttonStyle(NarButtonStyle(.primary,compact:true)).disabled(!canConnect)
                }
            }
            if let error=store.errors[kind] {
                Label { Text(error).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red)
            }
            if connected,let list=store.models[kind] {
                ModelPicker(kind:kind,models:list).frame(maxHeight:.infinity)
            } else if connected,let model=store.configs[kind]?.model {
                HStack(spacing:8) {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nar)
                    Text(model.name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                    Spacer()
                    Button("Change Model") { Task { await store.refresh(kind) } }.buttonStyle(NarButtonStyle(.secondary,compact:true)).disabled(busy)
                }
                .padding(12).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:11))
            }
            LText("Nar keeps the key in its settings folder on this Mac. Removing the connection deletes it.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        .onAppear {
            address=store.baseURL(kind)
            // A running local server needs nothing from the user: connect at once.
            if kind.isLocal,!connected,store.running.contains(kind) { Task { await store.connect(kind,key:nil,baseURL:address) } }
            if connected,store.models[kind] == nil,kind.isLocal { Task { await store.refresh(kind) } }
        }
        .onChange(of:store.running) { running in
            if kind.isLocal,!connected,running.contains(kind),!busy { Task { await store.connect(kind,key:nil,baseURL:address) } }
        }
        .confirmationDialog(L10n.text("Remove the \(kind.title) connection?"),isPresented:$confirmRemove) {
            Button(L10n.text("Remove"),role:.destructive) { store.remove(kind);key="";editingKey=false;editingAddress=false;address=kind.defaultBaseURL }
        }
    }

    private var header:some View {
        HStack(spacing:10) {
            Text(kind.title).font(.system(size:18,weight:.bold,design:.rounded))
            if busy { ProgressView().controlSize(.small) }
            Spacer()
            if connected {
                if store.activeKind == kind { NarPill(title:"In use",symbol:"checkmark",color:.nar) }
                else { Button("Use") { store.activate(kind) }.buttonStyle(NarButtonStyle(.primary,compact:true)) }
            }
        }
    }

    private var keyField:some View {
        SecureField(L10n.text(placeholder),text:$key).textFieldStyle(.roundedBorder)
            .onSubmit { connectNow() }
            .onChange(of:key) { value in
                // Connect by itself shortly after a full key is pasted.
                autoConnect?.cancel()
                let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
                guard trimmed.count>=20,kind != .custom else { return }
                autoConnect=Task { try? await Task.sleep(nanoseconds:700_000_000);if !Task.isCancelled { connectNow() } }
            }
    }
    private var placeholder:String {
        switch kind {
        case .openRouter:return "API key · sk-or-…"
        case .openAI:return "API key · sk-…"
        case .anthropic:return "API key · sk-ant-…"
        case .gemini:return "API key · AIza…"
        default:return "API key (optional)"
        }
    }
    private var canConnect:Bool {
        if busy { return false }
        if kind.needsKey,showsKey,key.trimmingCharacters(in:.whitespaces).isEmpty { return false }
        if kind == .custom,address.trimmingCharacters(in:.whitespaces).isEmpty { return false }
        return true
    }

    private func connectNow() {
        autoConnect?.cancel()
        guard canConnect else { return }
        let typed=key.trimmingCharacters(in:.whitespacesAndNewlines)
        let useKey:String?=showsKey ? (typed.isEmpty ? nil:typed):store.key(kind)
        Task {
            await store.connect(kind,key:useKey,baseURL:hasAddress ? address:kind.defaultBaseURL)
            if store.errors[kind] == nil { editingKey=false;editingAddress=false;key="" }
        }
    }
}

/// Search and choose a model. The chosen one comes first, then the recommended one (with a star).
private struct ModelPicker:View {
    enum Sort:String,CaseIterable { case recommended="Recommended",name="Name",price="Price",context="Context",newest="Newest" }
    let kind:AIProviderKind
    let models:[AIModel]
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var search=""
    @State private var freeOnly=false
    @State private var visionOnly=false
    @State private var sort:Sort = .recommended
    private var chosen:String? { store.configs[kind]?.model?.id }
    private var recommended:AIModel? { AIModelCatalog.recommended(kind,in:models) }
    private var hasPrices:Bool { models.contains { $0.inputPrice != nil } && !kind.isLocal }
    private var sorts:[Sort] { Sort.allCases.filter { ($0 != .price || hasPrices) && ($0 != .newest || models.contains { $0.created != nil }) && ($0 != .context || models.contains { $0.contextLength != nil }) } }
    private var filtered:Bool { freeOnly || visionOnly || sort != .recommended }
    private var shown:[AIModel] {
        let query=search.trimmingCharacters(in:.whitespaces)
        var list=models.filter { model in
            if !query.isEmpty,!model.name.localizedCaseInsensitiveContains(query),!model.id.localizedCaseInsensitiveContains(query) { return false }
            if freeOnly,!model.isFree { return false }
            if visionOnly,!model.vision { return false }
            return true
        }
        switch sort {
        case .recommended:
            for id in [recommended?.id,chosen].compactMap({ $0 }) { if let index=list.firstIndex(where:{ $0.id == id }) { list.insert(list.remove(at:index),at:0) } }
        case .name:list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .price:
            list.sort { left,right in
                let leftPrice=(left.inputPrice ?? .infinity)+(left.outputPrice ?? 0)
                let rightPrice=(right.inputPrice ?? .infinity)+(right.outputPrice ?? 0)
                return leftPrice<rightPrice
            }
        case .context:list.sort { ($0.contextLength ?? 0) > ($1.contextLength ?? 0) }
        case .newest:list.sort { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
        }
        return list
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("Search \(models.count) models"),text:$search).textFieldStyle(.plain)
                    if !search.isEmpty { Button { search="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Clear search")) }
                }.padding(.horizontal,9).padding(.vertical,6).background(NarPalette.inset,in:RoundedRectangle(cornerRadius:9))
                Menu {
                    if hasPrices { Toggle(L10n.text("Free only"),isOn:$freeOnly) }
                    Toggle(L10n.text("Sees pictures"),isOn:$visionOnly)
                    Divider()
                    Picker(L10n.text("Sort"),selection:$sort) { ForEach(sorts,id:\.self) { LText($0.rawValue).tag($0) } }.pickerStyle(.inline)
                } label:{ Image(systemName:filtered ? "line.3.horizontal.decrease.circle.fill":"line.3.horizontal.decrease.circle").font(.system(size:16)).foregroundStyle(filtered ? Color.nar:Color.secondary) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L10n.text("Filter and sort")).accessibilityLabel(L10n.text("Filter and sort"))
            }
            let list=shown
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(list) { model in
                            ModelRow(model:model,selected:chosen == model.id,recommended:model.id == recommended?.id,showPrice:hasPrices) { store.choose(model,for:kind) }.id(model.id)
                        }
                        if list.isEmpty { LText("No models match.").font(.caption).foregroundStyle(.secondary).padding(20) }
                    }.padding(4)
                }
                .onAppear { if let chosen { proxy.scrollTo(chosen,anchor:.center) } }
            }
            .frame(minHeight:180,maxHeight:320)
            .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(NarPalette.border))
        }
    }
}

/// One line per model: name, then pictures, context window and price.
private struct ModelRow:View {
    let model:AIModel
    let selected:Bool
    let recommended:Bool
    let showPrice:Bool
    let action:()->Void
    @State private var hovered=false
    var body:some View {
        Button(action:action) {
            HStack(spacing:8) {
                Image(systemName:selected ? "checkmark.circle.fill":"circle").font(.system(size:12)).foregroundStyle(selected ? Color.nar:Color.secondary.opacity(0.4))
                Text(model.name).font(.system(size:12.5,weight:selected ? .semibold:.regular)).lineLimit(1).truncationMode(.middle)
                if recommended { Image(systemName:"star.fill").font(.system(size:8.5)).foregroundStyle(Color.nar).help(L10n.text("Recommended")).accessibilityLabel(L10n.text("Recommended")) }
                Spacer(minLength:6)
                Image(systemName:"eye").font(.system(size:10)).foregroundStyle(.secondary).opacity(model.vision ? 1:0).help(L10n.text("Sees pictures")).accessibilityHidden(!model.vision)
                Text(model.contextLength.map(Self.tokens) ?? "").font(.system(size:11,design:.rounded)).foregroundStyle(.secondary).frame(width:36,alignment:.trailing).help(L10n.text("Context window"))
                if showPrice { Text(Self.price(model)).font(.system(size:11,design:.rounded)).foregroundStyle(model.isFree ? NarPalette.forest:.secondary).frame(width:84,alignment:.trailing).help(L10n.text("Dollars per million tokens: input / output")) }
            }
            .padding(.horizontal,8).padding(.vertical,5)
            .background(RoundedRectangle(cornerRadius:7).fill(selected ? Color.nar.opacity(0.12):hovered ? Color.primary.opacity(0.045):.clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered=$0 }.help(model.id).accessibilityAddTraits(selected ? .isSelected:[])
    }
    static func tokens(_ value:Int) -> String { value>=1_000_000 ? "\(value/1_000_000)M":value>=1_000 ? "\(value/1_000)K":"\(value)" }
    static func price(_ model:AIModel) -> String {
        if model.isFree { return L10n.text("Free") }
        guard let input=model.inputPrice,let output=model.outputPrice else { return "—" }
        func format(_ value:Double) -> String { value<0.1 ? String(format:"$%.3f",value):value<10 ? String(format:"$%.2f",value):String(format:"$%.0f",value) }
        return "\(format(input)) / \(format(output))"
    }
}
