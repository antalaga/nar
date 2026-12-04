import SwiftUI
import NarCore

struct EPUBOptionsView:View {
    @ObservedObject var state:AppState
    let inputs:[URL]
    @State private var layout="reflowable"
    var body:some View {
        VStack(spacing:0) {
        ToolWindowHeader(symbol:"book",title:"PDF to EPUB",subtitle:L10n.text("Choose how the pages are converted."))
        Divider()
        VStack(alignment:.leading,spacing:22) {
            VStack(alignment:.leading,spacing:13) {
                Picker("Layout",selection:$layout) { Text("Flexible, reflowable text").tag("reflowable");Text("Keep the original pages").tag("fixed") }.pickerStyle(.radioGroup)
                Text(layout=="fixed" ? "Keeps the look and dimensions of each page. Best for visual layouts.":"Text adapts to the reader’s screen and font size. Best for reading.").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(19).narCard(radius:18)
            HStack { Label(ConversionOriginal.sendsToTrash ? "Undo brings the original back":"Your original stays safe",systemImage:ConversionOriginal.sendsToTrash ? "arrow.uturn.backward":"lock").font(.system(size:10)).foregroundStyle(.secondary);Spacer();Button("Make EPUB") { var options=FormatPreferences.shared.options(for:"epub");options.epubLayout=layout;state.execute(.convert("epub"),options:options,inputs:inputs,replaceOriginals:ConversionOriginal.sendsToTrash) }.buttonStyle(NarButtonStyle(.primary)).disabled(state.working) }
            JobProgressView(state:state)
        }.padding(28)
        }.frame(minWidth:470,minHeight:310).background(NarPalette.canvas)
        .background(EditorKeyboardShortcuts(enabled:false,closesOnEscape:true) { _ in false }).tint(.nar).narAnimation(value:layout).onAppear { layout=FormatPreferences.shared.profile(for:"epub").epubLayout }
    }
}
