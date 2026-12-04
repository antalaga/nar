import SwiftUI
import AppKit
import NarCore

/// Typing a text mark right on the picture. It shows the text at its real size and color, so
/// what you type is what is saved. Return or a click elsewhere ends the typing.
struct InlineTextEditor:View {
    @Binding var text:String
    let font:Font
    let color:Color
    var centered=false
    let onEnd:()->Void
    @FocusState private var focused:Bool
    var body:some View {
        TextField("",text:$text,axis:.vertical)
            .textFieldStyle(.plain).font(font).foregroundStyle(color)
            .multilineTextAlignment(centered ? .center:.leading)
            .lineLimit(1...8)
            .focused($focused)
            .onAppear { DispatchQueue.main.async { focused=true } }
            .onSubmit(onEnd)
            .onChange(of:focused) { if !$0 { onEnd() } }
            .onExitCommand(perform:onEnd)
            .accessibilityIdentifier("InlineTextEditor")
    }

    /// The font the photo uses for a text mark, at `size` points on screen.
    static func markFont(_ family:String,size:CGFloat)->Font {
        let design:Font.Design = family == "rounded" ? .rounded:family == "serif" ? .serif:family == "monospaced" ? .monospaced:.default
        return .system(size:max(4,size),weight:.semibold,design:design)
    }
}
