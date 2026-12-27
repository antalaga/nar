import SwiftUI
import NarCore

struct EPUBOptionsView:View {
    @ObservedObject var state:AppState
    let inputs:[URL]
    @State private var layout="reflowable"
    var body:some View {
        VStack(spacing:0) {
        ToolWindowHeader(symbol:"book",title:"PDF to EPUB")
        Divider()
        VStack(alignment:.leading,spacing:22) {
            VStack(alignment:.leading,spacing:13) {
                Picker("Layout",selection:$layout) { Text("Flexible, reflowable text").tag("reflowable");Text("Keep the original pages").tag("fixed") }.pickerStyle(.radioGroup)
            }.padding(19).narCard(radius:18)
            HStack { Spacer();Button("Make EPUB") { var options=FormatPreferences.shared.options(for:"epub");options.epubLayout=layout;state.execute(.convert("epub"),options:options,inputs:inputs,replaceOriginals:false) }.buttonStyle(NarButtonStyle(.primary)).disabled(state.working) }
            JobProgressView(state:state)
        }.padding(28)
        }.frame(minWidth:470,minHeight:230).background(NarPalette.canvas)
        .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false }).tint(.nar).narAnimation(value:layout).onAppear { layout=FormatPreferences.shared.options(for:"epub").epubLayout }
    }
}
