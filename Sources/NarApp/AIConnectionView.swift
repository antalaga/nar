import SwiftUI
import NarCore

/// Settings › AI: one service, its key and model, then optional web search and the text actions.
struct AIConnectionSettingsView:View {
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var service:AIProviderKind?
    @State private var key=""
    @State private var address=""
    @State private var editingKey=false
    @State private var editingAddress=false
    @State private var confirmRemove=false
    @State private var showsModels=false
    @State private var firecrawlKey=""
    @State private var editingFirecrawl=false
    @State private var confirmRemoveFirecrawl=false
    init() { _service=State(initialValue:AIConnectionStore.shared.activeKind) }
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"AI").padding(.bottom,4)
            GroupBox("Service") { serviceSection }
            // Web search and text actions do nothing without a service. A saved search key can always be removed.
            if store.hasActiveService || store.hasFirecrawl { GroupBox("Web search") { firecrawlSection } }
            if store.hasActiveService { TextActionSettingsView() }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
        .onAppear { if let service { address=store.baseURL(service) } }
        .onChange(of:service) { _ in serviceChanged() }
        .onChange(of:store.running) { running in
            if let service,service.isLocal,!store.isConnected(service),running.contains(service),!store.loading.contains(service) { connect(service) }
        }
        .task { await store.detectLocalServers() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in Task { await store.detectLocalServers() } }
        .sheet(isPresented:$showsModels) { ModelSheet(kind:service ?? .openRouter) }
        .confirmationDialog(L10n.text("Remove the connection?"),isPresented:$confirmRemove) {
            Button(L10n.text("Remove"),role:.destructive) {
                guard let service else { return }
                store.remove(service);self.service=store.activeKind;key="";editingKey=false;editingAddress=false
            }
        }
        .confirmationDialog(L10n.text("Remove the Firecrawl connection?"),isPresented:$confirmRemoveFirecrawl) {
            Button(L10n.text("Remove"),role:.destructive) { store.removeFirecrawl();firecrawlKey="";editingFirecrawl=false }
        }
    }
    // MARK: Service

    @ViewBuilder private var serviceSection:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                LText("Provider");Spacer()
                Picker("Service",selection:$service) {
                    Text(L10n.text("Off")).tag(AIProviderKind?.none)
                    ForEach(AIProviderKind.allCases) { kind in Text(kind.title).tag(Optional(kind)) }
                }.labelsHidden().frame(maxWidth:240)
            }
            if let service {
                if store.isConnected(service) { connectedRows(service) } else { connectRows(service) }
                if let error=store.errors[service] { Label { Text(error).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red) }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
    }

    @ViewBuilder private func connectedRows(_ service:AIProviderKind) -> some View {
        if asksKey(service) {
            HStack(spacing:10) {
                Label(L10n.text("Key saved"),systemImage:"key.fill").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("Change…")) { editingKey=true;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                Button(L10n.text("Remove…"),role:.destructive) { confirmRemove=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
        } else {
            HStack(spacing:10) {
                Label(L10n.text("No key needed"),systemImage:"lock.open").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("Remove…"),role:.destructive) { confirmRemove=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
        }
        if hasAddress(service),service == .custom,!editingAddress {
            HStack(spacing:10) {
                LText("Address").font(.caption).foregroundStyle(.secondary)
                Text(verbatim:store.baseURL(service)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button(L10n.text("Change…")) { editingAddress=true;address=store.baseURL(service) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
        }
        modelRow(service)
        if editingKey || editingAddress {
            if editingAddress { addressField(service) }
            if editingKey { keyField(service) }
            connectButtons(service)
        }
    }

    @ViewBuilder private func connectRows(_ service:AIProviderKind) -> some View {
        if hasAddress(service) { addressField(service) }
        if asksKey(service) { keyField(service) }
        connectButtons(service)
    }

    private func modelRow(_ service:AIProviderKind) -> some View {
        HStack(spacing:12) {
            LText("Model");Spacer()
            if let model=store.configs[service]?.model {
                Text(model.name).font(.system(size:12.5,weight:.medium)).lineLimit(1).truncationMode(.middle)
            }
            Button(L10n.text("Choose…")) { showsModels=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
        }
    }

    private func keyField(_ service:AIProviderKind) -> some View {
        SecureField(L10n.text(placeholder(service)),text:$key).textFieldStyle(.roundedBorder).onSubmit { connect(service) }
    }

    private func addressField(_ service:AIProviderKind) -> some View {
        TextField(service == .custom ? "https://example.com/v1":service.defaultBaseURL,text:$address).textFieldStyle(.roundedBorder).onSubmit { connect(service) }
    }

    private func connectButtons(_ service:AIProviderKind) -> some View {
        HStack(spacing:8) {
            if let page=service.keyPage,(editingKey || !store.isConnected(service)) { Link(destination:page) { Label { LText("Get a Key") } icon:{ Image(systemName:"arrow.up.right") } }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
            Spacer()
            if editingKey || editingAddress { Button(L10n.text("Cancel")) { editingKey=false;editingAddress=false;key="";address=store.baseURL(service) }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
            Button(L10n.text("Connect")) { connect(service) }.buttonStyle(NarButtonStyle(.primary,compact:true)).disabled(!canConnect(service))
        }
    }

    // MARK: Web search

    @ViewBuilder private var firecrawlSection:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                LText("Firecrawl")
                Spacer()
                if store.hasFirecrawl {
                    Label(L10n.text("Connected"),systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(NarPalette.forest)
                    if store.firecrawlLoading { ProgressView().controlSize(.small) }
                    Button(L10n.text("Change…")) { editingFirecrawl=true;firecrawlKey="" }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    Button(L10n.text("Remove…"),role:.destructive) { confirmRemoveFirecrawl=true }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                }
            }
            if store.hasFirecrawl,!editingFirecrawl,let credits=store.firecrawlCredits {
                Text(L10n.text("Credits left")+": "+credits.formatted()).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
            }
            if !store.hasFirecrawl || editingFirecrawl {
                SecureField(L10n.text("API key · fc-…"),text:$firecrawlKey).textFieldStyle(.roundedBorder).onSubmit { connectFirecrawl() }
                HStack(spacing:8) {
                    Link(destination:FirecrawlSearch.keyPage) { Label { LText("Get a Key") } icon:{ Image(systemName:"arrow.up.right") } }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                    Spacer()
                    if editingFirecrawl,store.hasFirecrawl { Button(L10n.text("Cancel")) { editingFirecrawl=false;firecrawlKey="" }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                    Button(L10n.text("Connect")) { connectFirecrawl() }.buttonStyle(NarButtonStyle(.primary,compact:true)).disabled(firecrawlKey.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || store.firecrawlLoading)
                }
            }
            if let error=store.firecrawlError { Label { Text(error).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red) }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
        .task { await store.refreshFirecrawlCredits() }
    }

    // MARK: Actions

    private func serviceChanged() {
        key="";editingKey=false;editingAddress=false
        guard let service else { store.deactivate();return }
        address=store.baseURL(service)
        if store.isConnected(service) { store.activate(service) }
        else { store.deactivate();if service.isLocal,store.running.contains(service) { connect(service) } }
    }
    private func connect(_ service:AIProviderKind) {
        guard canConnect(service) else { return }
        let typed=key.trimmingCharacters(in:.whitespacesAndNewlines)
        let used=typed.isEmpty ? (store.isConnected(service) ? store.key(service):nil):typed
        Task {
            await store.connect(service,key:used,baseURL:hasAddress(service) ? address:service.defaultBaseURL)
            if store.errors[service] == nil { editingKey=false;editingAddress=false;key="" }
        }
    }
    private func connectFirecrawl() {
        let value=firecrawlKey.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        Task {
            await store.connectFirecrawl(key:value)
            if store.firecrawlError == nil { firecrawlKey="";editingFirecrawl=false }
        }
    }
    private func canConnect(_ service:AIProviderKind) -> Bool {
        if store.loading.contains(service) { return false }
        if hasAddress(service),address.trimmingCharacters(in:.whitespaces).isEmpty { return false }
        if asksKey(service),!store.isConnected(service),key.trimmingCharacters(in:.whitespaces).isEmpty { return false }
        return true
    }
    private func asksKey(_ service:AIProviderKind) -> Bool { service.needsKey }
    private func hasAddress(_ service:AIProviderKind) -> Bool { service == .custom || service.isLocal }
    private func placeholder(_ service:AIProviderKind) -> String {
        switch service {
        case .openRouter:return "API key · sk-or-…"
        case .openAI:return "API key · sk-…"
        case .anthropic:return "API key · sk-ant-…"
        case .gemini:return "API key · AIza…"
        default:return "API key (optional)"
        }
    }
}

/// Choose the model for one service, then close.
private struct ModelSheet:View {
    let kind:AIProviderKind
    @ObservedObject private var store=AIConnectionStore.shared
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Text(kind.title).font(.system(size:18,weight:.bold,design:.rounded))
                Spacer()
                Button(L10n.text("Reload Models")) { Task { await store.refresh(kind) } }.buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(store.loading.contains(kind))
                Button(L10n.text("Done")) { dismiss() }.buttonStyle(NarButtonStyle(.secondary,compact:true)).keyboardShortcut(.defaultAction)
            }.padding(18)
            Divider()
            if let models=store.models[kind] {
                ModelPicker(kind:kind,models:models) { dismiss() }.padding(18)
            } else if store.loading.contains(kind) { ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity) }
            else {
                VStack(spacing:10) {
                    LText("No models loaded.").font(.callout).foregroundStyle(.secondary)
                    if let error=store.errors[kind] { Text(error).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).padding(.horizontal,30) }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(width:560,height:600).background(NarPalette.canvas).tint(.nar)
        .task { if store.models[kind] == nil,!store.loading.contains(kind) { await store.refresh(kind) } }
    }
}

/// Search and choose a model. The chosen one comes first, then the recommended one (with a star).
private struct ModelPicker:View {
    enum Sort:String,CaseIterable { case recommended="Recommended",name="Name",input="Input price",output="Output price",context="Context",newest="Newest" }
    let kind:AIProviderKind
    let models:[AIModel]
    var onPick:()->Void = {}
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var search=""
    @State private var freeOnly=false
    @State private var visionOnly=false
    @State private var sort:Sort = .recommended
    private var chosen:String? { store.configs[kind]?.model?.id }
    private var recommended:AIModel? { AIModelCatalog.recommended(kind,in:models) }
    private var hasPrices:Bool { models.contains { $0.inputPrice != nil } && !kind.isLocal }
    private var sorts:[Sort] { Sort.allCases.filter { sort in
        if sort == .input || sort == .output { return hasPrices }
        if sort == .newest { return models.contains { $0.created != nil } }
        if sort == .context { return models.contains { $0.contextLength != nil } }
        return true
    } }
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
        case .input:
            list.sort { left,right in
                let leftInput=left.inputPrice ?? .infinity,rightInput=right.inputPrice ?? .infinity
                if leftInput != rightInput { return leftInput<rightInput }
                return (left.outputPrice ?? .infinity)<(right.outputPrice ?? .infinity)
            }
        case .output:
            list.sort { left,right in
                let leftOutput=left.outputPrice ?? .infinity,rightOutput=right.outputPrice ?? .infinity
                if leftOutput != rightOutput { return leftOutput<rightOutput }
                return (left.inputPrice ?? .infinity)<(right.inputPrice ?? .infinity)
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
                            ModelRow(model:model,selected:chosen == model.id,recommended:model.id == recommended?.id,showPrice:hasPrices) { store.choose(model,for:kind);onPick() }.id(model.id)
                        }
                        if list.isEmpty { LText("No models match.").font(.caption).foregroundStyle(.secondary).padding(20) }
                    }.padding(4)
                }
                .onAppear { if let chosen { proxy.scrollTo(chosen,anchor:.center) } }
            }
            .frame(minHeight:180,maxHeight:.infinity)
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
