import SwiftUI
import NarCore

/// Settings › AI Connection: choose a service, paste a key, pick a model.
struct AIConnectionSettingsView:View {
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var selected:AIProviderKind = AIConnectionStore.shared.activeKind ?? .openRouter
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:18) {
            NarPageHeading(title:"AI Connection")
            LazyVGrid(columns:[GridItem(.adaptive(minimum:128),spacing:8)],spacing:8) {
                ForEach(AIProviderKind.allCases) { kind in
                    ProviderChip(kind:kind,status:status(kind),selected:selected == kind) { selected=kind }
                }
            }
            ProviderDetail(kind:selected).id(selected)
        }.padding(24) }
        .task { await store.detectLocalServers() }
    }
    private func status(_ kind:AIProviderKind) -> ProviderChip.Status {
        if store.activeKind == kind,store.isConnected(kind) { return .inUse }
        if store.isConnected(kind) { return .connected }
        if store.running.contains(kind) { return .running }
        return .none
    }
}

/// A small button per service. The dot shows its state: accent in use, green connected, green ring found on this Mac.
private struct ProviderChip:View {
    enum Status { case none,running,connected,inUse }
    let kind:AIProviderKind
    let status:Status
    let selected:Bool
    let action:()->Void
    var body:some View {
        Button(action:action) {
            HStack(spacing:8) {
                Image(systemName:kind.symbol).font(.system(size:13,weight:.semibold)).foregroundStyle(Color.nar).frame(width:18)
                Text(kind.title).font(.system(size:12.5,weight:.semibold,design:.rounded)).lineLimit(1)
                Spacer(minLength:4)
                dot
            }
            .padding(.horizontal,11).padding(.vertical,9)
            .background(selected ? Color.nar.opacity(0.10):NarPalette.surface,in:RoundedRectangle(cornerRadius:11,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:11,style:.continuous).strokeBorder(selected ? Color.nar:NarPalette.border,lineWidth:selected ? 1.5:1))
            .contentShape(RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[]).accessibilityValue(L10n.text(statusName)).help(L10n.text(statusName))
    }
    @ViewBuilder private var dot:some View {
        switch status {
        case .inUse:Circle().fill(Color.nar).frame(width:7,height:7)
        case .connected:Circle().fill(NarPalette.forest).frame(width:7,height:7)
        case .running:Circle().strokeBorder(NarPalette.forest,lineWidth:1.5).frame(width:7,height:7)
        case .none:EmptyView()
        }
    }
    private var statusName:String {
        switch status { case .inUse:return "In use";case .connected:return "Connected";case .running:return "Running on this Mac";case .none:return "Not set up" }
    }
}

private struct ProviderDetail:View {
    let kind:AIProviderKind
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var key=""
    @State private var address=""
    @State private var editingKey=false
    @State private var confirmRemove=false
    @State private var autoConnect:Task<Void,Never>?
    private var connected:Bool { store.isConnected(kind) }
    private var busy:Bool { store.loading.contains(kind) }
    private var showsAddress:Bool { kind == .custom || kind.isLocal }
    private var asksKey:Bool { kind.needsKey || kind == .custom }
    private var keySaved:Bool { store.configs[kind]?.hasKey == true && !editingKey }

    var body:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:14) {
                header
                if showsAddress { addressRow }
                if asksKey { keyRow }
                else if needsConnectButton { HStack { Spacer();connectButton } }
                if let error=store.errors[kind] {
                    Label { Text(error).textSelection(.enabled) } icon:{ Image(systemName:"exclamationmark.triangle.fill") }.font(.caption).foregroundStyle(.red)
                }
                if connected,let list=store.models[kind] {
                    ModelPicker(kind:kind,models:list)
                } else if connected,let model=store.configs[kind]?.model {
                    HStack {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nar)
                        Text(model.name).font(.system(size:13,weight:.semibold))
                        Spacer()
                        Button("Change Model") { Task { await store.refresh(kind) } }.buttonStyle(NarButtonStyle(.secondary,compact:true)).disabled(busy)
                    }
                }
            }
        } label:{ EmptyView() }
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
            Button(L10n.text("Remove"),role:.destructive) { store.remove(kind);key="";editingKey=false;address=kind.defaultBaseURL }
        }
    }

    private var header:some View {
        HStack(spacing:10) {
            Image(systemName:kind.symbol).font(.system(size:16,weight:.semibold)).foregroundStyle(Color.nar)
            Text(kind.title).font(.system(size:16,weight:.bold,design:.rounded))
            if busy { ProgressView().controlSize(.small).padding(.leading,4) }
            Spacer()
            if let page=kind.keyPage,!connected {
                Link(destination:page) { Label { LText(kind.isLocal ? "Download":"Get a Key") } icon:{ Image(systemName:"arrow.up.right") } }
                    .buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
            if connected {
                if store.activeKind == kind { NarPill(title:"In use",symbol:"checkmark",color:.nar) }
                else { Button("Use") { store.activate(kind) }.buttonStyle(NarButtonStyle(.primary,compact:true)) }
                Button { Task { await store.refresh(kind) } } label:{ Image(systemName:"arrow.clockwise") }
                    .buttonStyle(NarButtonStyle(.quiet,compact:true)).disabled(busy).help(L10n.text("Reload models")).accessibilityLabel(L10n.text("Reload models"))
            }
            if store.configs[kind] != nil {
                Button { confirmRemove=true } label:{ Image(systemName:"trash") }
                    .buttonStyle(NarButtonStyle(.quiet,compact:true)).help(L10n.text("Remove")).accessibilityLabel(L10n.text("Remove"))
            }
        }
    }

    private var keyRow:some View {
        HStack(spacing:8) {
            if keySaved {
                Image(systemName:"key.fill").foregroundStyle(NarPalette.forest)
                Text(verbatim:"••••••••••••").foregroundStyle(.secondary)
                Spacer()
                Button("Change Key") { editingKey=true;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                if needsConnectButton { connectButton }
            } else {
                SecureField(L10n.text(placeholder),text:$key).textFieldStyle(.roundedBorder)
                    .onSubmit { connectNow() }
                    .onChange(of:key) { value in
                        // Connect by itself shortly after a full key is pasted.
                        autoConnect?.cancel()
                        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard trimmed.count>=20,kind != .custom else { return }
                        autoConnect=Task { try? await Task.sleep(nanoseconds:700_000_000);if !Task.isCancelled { connectNow() } }
                    }
                if editingKey { Button("Cancel") { editingKey=false;key="" }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                connectButton
            }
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

    private var addressRow:some View {
        TextField(kind == .custom ? "https://example.com/v1":kind.defaultBaseURL,text:$address).textFieldStyle(.roundedBorder).onSubmit { connectNow() }
    }

    private var connectButton:some View {
        Button("Connect") { connectNow() }
            .buttonStyle(NarButtonStyle(.primary,compact:true))
            .disabled(busy || (kind.needsKey && !keySaved && key.trimmingCharacters(in:.whitespaces).isEmpty) || (kind == .custom && address.trimmingCharacters(in:.whitespaces).isEmpty))
    }
    private var needsConnectButton:Bool {
        if !connected || editingKey { return true }
        return showsAddress && address != store.baseURL(kind)
    }

    private func connectNow() {
        autoConnect?.cancel()
        let typed=key.trimmingCharacters(in:.whitespacesAndNewlines)
        let useKey:String?=typed.isEmpty ? (editingKey ? nil:store.key(kind)):typed
        if kind.needsKey,(useKey ?? "").isEmpty { store.errors[kind]=AIError.missingKey.errorDescription;return }
        Task {
            await store.connect(kind,key:useKey,baseURL:showsAddress ? address:kind.defaultBaseURL)
            if store.errors[kind] == nil { editingKey=false;key="" }
        }
    }
}

/// Search, filter and choose a model. The recommended one comes first and has a star.
private struct ModelPicker:View {
    enum Sort:String,CaseIterable { case recommended="Recommended",name="Name",price="Price",context="Context",newest="Newest" }
    let kind:AIProviderKind
    let models:[AIModel]
    @ObservedObject private var store=AIConnectionStore.shared
    @State private var search=""
    @State private var freeOnly=false
    @State private var visionOnly=false
    @State private var sort:Sort = .recommended
    private var recommended:AIModel? { AIModelCatalog.recommended(kind,in:models) }
    private var hasPrices:Bool { models.contains { $0.inputPrice != nil } && !kind.isLocal }
    private var hasDates:Bool { models.contains { $0.created != nil } }
    private var hasContext:Bool { models.contains { $0.contextLength != nil } }
    private var shown:[AIModel] {
        let query=search.trimmingCharacters(in:.whitespaces)
        var list=models.filter { model in
            (query.isEmpty || model.name.localizedCaseInsensitiveContains(query) || model.id.localizedCaseInsensitiveContains(query))
                && (!freeOnly || model.isFree) && (!visionOnly || model.vision)
        }
        switch sort {
        case .recommended:if let recommended,let index=list.firstIndex(of:recommended) { list.insert(list.remove(at:index),at:0) }
        case .name:list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .price:list.sort { ($0.inputPrice ?? .infinity)+($0.outputPrice ?? 0) < ($1.inputPrice ?? .infinity)+($1.outputPrice ?? 0) }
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
                if hasPrices { Toggle(L10n.text("Free"),isOn:$freeOnly).toggleStyle(.button).controlSize(.small) }
                Toggle(isOn:$visionOnly) { Image(systemName:"eye") }.toggleStyle(.button).controlSize(.small).help(L10n.text("Sees pictures")).accessibilityLabel(L10n.text("Sees pictures"))
                Picker("Sort",selection:$sort) {
                    ForEach(Sort.allCases.filter { ($0 != .price || hasPrices) && ($0 != .newest || hasDates) && ($0 != .context || hasContext) },id:\.self) { LText($0.rawValue).tag($0) }
                }.labelsHidden().frame(width:122)
            }
            let list=shown
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(list) { model in
                            ModelRow(model:model,selected:store.configs[kind]?.model?.id == model.id,recommended:model.id == recommended?.id,showPrice:hasPrices) { store.choose(model,for:kind) }.id(model.id)
                        }
                        if list.isEmpty { LText("No models match.").font(.caption).foregroundStyle(.secondary).padding(20) }
                    }.padding(4)
                }
                .onAppear { if let id=store.configs[kind]?.model?.id { proxy.scrollTo(id,anchor:.center) } }
            }
            .frame(height:340)
            .background(NarPalette.inset,in:RoundedRectangle(cornerRadius:11))
        }
    }
}

private struct ModelRow:View {
    let model:AIModel
    let selected:Bool
    let recommended:Bool
    let showPrice:Bool
    let action:()->Void
    @State private var hovered=false
    var body:some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:selected ? "checkmark.circle.fill":"circle").foregroundStyle(selected ? Color.nar:Color.secondary.opacity(0.5))
                VStack(alignment:.leading,spacing:2) {
                    HStack(spacing:6) {
                        Text(model.name).font(.system(size:12.5,weight:.semibold)).lineLimit(1)
                        if recommended { Image(systemName:"star.fill").font(.system(size:9)).foregroundStyle(Color.nar).help(L10n.text("Recommended")).accessibilityLabel(L10n.text("Recommended")) }
                    }
                    if model.name != model.id { Text(model.id).font(.system(size:10.5,design:.monospaced)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength:8)
                if model.vision { Image(systemName:"eye").font(.system(size:11)).foregroundStyle(.secondary).help(L10n.text("Sees pictures")) }
                if let context=model.contextLength { Text(Self.tokens(context)).font(.system(size:10.5,design:.rounded)).foregroundStyle(.secondary).frame(minWidth:34,alignment:.trailing).help(L10n.text("Context window")) }
                if showPrice { Text(Self.price(model)).font(.system(size:10.5,design:.rounded)).foregroundStyle(model.isFree ? NarPalette.forest:.secondary).frame(minWidth:86,alignment:.trailing).help(L10n.text("Dollars per million tokens: input / output")) }
            }
            .padding(.horizontal,10).padding(.vertical,7)
            .background(RoundedRectangle(cornerRadius:8).fill(selected ? Color.nar.opacity(0.10):hovered ? Color.primary.opacity(0.04):.clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered=$0 }.accessibilityAddTraits(selected ? .isSelected:[])
    }
    static func tokens(_ value:Int) -> String { value>=1_000_000 ? "\(value/1_000_000)M":value>=1_000 ? "\(value/1_000)K":"\(value)" }
    static func price(_ model:AIModel) -> String {
        if model.isFree { return L10n.text("Free") }
        guard let input=model.inputPrice,let output=model.outputPrice else { return "—" }
        func format(_ value:Double) -> String { value<0.1 ? String(format:"$%.3f",value):value<10 ? String(format:"$%.2f",value):String(format:"$%.0f",value) }
        return "\(format(input)) / \(format(output))"
    }
}
