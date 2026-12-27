import SwiftUI
import NarCore

/// Text actions in Settings › AI, shown only while a service is in use: the language Translate starts with (the last one used) and the prompt of each text action.
struct TextActionSettingsView:View {
    @ObservedObject private var settings=TextActionSettings.shared
    @State private var confirmReset=false
    /// The prompt open for editing. One at a time keeps the page short.
    @State private var openPrompt:TextAction?
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            GroupBox("Text actions") {
                VStack(spacing:14) {
                    HStack {
                        LText("Translate into")
                        Spacer()
                        Picker("Translate into",selection:Binding(get:{settings.preferredLanguage},set:{settings.use($0)})) {
                            ForEach(TextAction.languages,id:\.self) { Text(L10n.text($0)).tag($0) }
                        }.labelsHidden().frame(width:220)
                    }
                    HStack {
                        LText("Explain Simpler")
                        Spacer()
                        Picker("Explain Simpler",selection:Binding(get:{settings.simplicity},set:{settings.simplicity=$0})) {
                            ForEach(Array(TextAction.simplicityLevels),id:\.self) { level in LText(TextAction.simplicityNames[level-1]).tag(level) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width:300)
                    }
                }.padding(10)
            }
            GroupBox("Prompts") {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(TextAction.allCases) { action in prompt(action) }
                }.padding(10)
            }
            HStack { Spacer();Button(L10n.text("Return to Defaults")) { confirmReset=true }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
        }
        .confirmationDialog(L10n.text("Return all prompts to their defaults?"),isPresented:$confirmReset) {
            Button(L10n.text("Return to Defaults"),role:.destructive) { settings.restoreDefaults();settings.simplicity=TextAction.defaultSimplicity }
        }
    }
    private func prompt(_ action:TextAction)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Button { openPrompt=openPrompt == action ? nil:action } label:{
                    HStack(spacing:10) {
                        Image(systemName:action.symbol).frame(width:18)
                        LText(action.title)
                        Spacer()
                        Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(openPrompt == action ? 90:0))
                    }.font(.system(size:13,weight:.medium)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(L10n.text(openPrompt == action ? "Open":"Closed"))
                if openPrompt == action,!settings.isDefault(action) {
                    Button(L10n.text("Reset")) { settings.setPrompt(action.defaultPrompt,for:action) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                }
            }
            if openPrompt == action {
                TextEditor(text:Binding(get:{settings.prompt(action)},set:{settings.setPrompt($0,for:action)}))
                    .font(.system(size:13)).frame(minHeight:150).scrollContentBackground(.hidden).padding(6)
                    .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
            }
        }
    }
}
