import SwiftUI
import NarCore

/// Settings › Text: the language Translate uses first and the prompt of each text action.
struct TextActionSettingsView:View {
    @ObservedObject private var settings=TextActionSettings.shared
    @ObservedObject private var store=AIConnectionStore.shared
    @Binding var section:SettingsSection
    @State private var confirmReset=false
    static let levelNames=["A little","Simpler","Simple","Very simple","Simplest"]
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            NarPageHeading(title:"Text").padding(.bottom,4)
            GroupBox("How to use") {
                VStack(alignment:.leading,spacing:10) {
                    LText("Select text in any app. Hold a wheel key and drag the text. Drop it on an action.").fixedSize(horizontal:false,vertical:true)
                    if !store.hasActiveService {
                        HStack(spacing:10) {
                            Image(systemName:"exclamationmark.circle").foregroundStyle(.orange)
                            LText("Text actions need an AI service.").foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.text("Open AI Settings")) { section = .ai }.buttonStyle(NarButtonStyle(.secondary,compact:true))
                        }
                    }
                }
            }
            GroupBox("Translate") {
                HStack {
                    LText("Preferred language")
                    Spacer()
                    Picker("Preferred language",selection:Binding(get:{settings.preferredLanguage},set:{settings.preferredLanguage=$0})) {
                        ForEach(TextAction.languages,id:\.self) { Text(L10n.text($0)).tag($0) }
                    }.labelsHidden().frame(width:220)
                }
                LText("The result window can also translate into other languages.").font(.system(size:12)).foregroundStyle(.secondary)
            }
            GroupBox("Explain Simpler") {
                HStack {
                    LText("Start at")
                    Spacer()
                    Picker("Start at",selection:Binding(get:{settings.simplicity},set:{settings.simplicity=$0})) {
                        ForEach(Array(TextAction.simplicityLevels),id:\.self) { level in LText(Self.levelNames[level-1]).tag(level) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:380)
                }
                LText("Drag the scale in the result window to change it for one text.").font(.system(size:12)).foregroundStyle(.secondary)
            }
            GroupBox("Prompts") {
                VStack(alignment:.leading,spacing:18) {
                    ForEach(TextAction.allCases) { action in prompt(action) }
                    LText("In the Translate prompt, {language} is the language you choose.").font(.system(size:12)).foregroundStyle(.secondary)
                }
            }
            HStack { Spacer();Button(L10n.text("Return to Defaults")) { confirmReset=true }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
        }.padding(26).frame(maxWidth:680) }.frame(maxWidth:.infinity)
        .confirmationDialog(L10n.text("Return all prompts to their defaults?"),isPresented:$confirmReset) {
            Button(L10n.text("Return to Defaults"),role:.destructive) { settings.restoreDefaults();settings.simplicity=TextAction.defaultSimplicity }
        }
    }
    private func prompt(_ action:TextAction)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Label { LText(action.title) } icon:{ Image(systemName:action.symbol) }.font(.system(size:13,weight:.medium))
                Spacer()
                if !settings.isDefault(action) {
                    Button(L10n.text("Reset")) { settings.setPrompt(action.defaultPrompt,for:action) }.buttonStyle(NarButtonStyle(.quiet,compact:true))
                }
            }
            TextEditor(text:Binding(get:{settings.prompt(action)},set:{settings.setPrompt($0,for:action)}))
                .font(.system(size:12)).frame(height:64).scrollContentBackground(.hidden).padding(6)
                .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
        }
    }
}
