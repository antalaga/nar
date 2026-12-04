import SwiftUI

/// The header of every Nar tool window: a large close button, the tool's symbol and title, and
/// room for controls on the right. Drag the empty part to move the window.
struct ToolWindowHeader<Trailing:View>:View {
    var symbol:String
    var title:String
    var subtitle:String=""
    var verbatimTitle=false
    @ViewBuilder var trailing:()->Trailing
    var body:some View {
        HStack(spacing:14) {
            WindowCloseButton().frame(width:34,height:34)
            ZStack {
                WindowDragRegion()
                HStack(spacing:13) {
                    Image(systemName:symbol).font(.system(size:19,weight:.medium)).foregroundStyle(Color.nar).frame(width:44,height:44).background(NarPalette.sand,in:RoundedRectangle(cornerRadius:14))
                    VStack(alignment:.leading,spacing:4) {
                        Group { if verbatimTitle { Text(verbatim:title) } else { LText(title) } }
                            .font(.system(size:21,weight:.bold,design:.rounded)).tracking(-0.5).lineLimit(1).truncationMode(.middle)
                        if !subtitle.isEmpty { Text(verbatim:subtitle).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    Spacer(minLength:8)
                }.allowsHitTesting(false)
            }
            trailing()
        }.padding(.horizontal,20).padding(.vertical,17).frame(height:82)
    }
}
extension ToolWindowHeader where Trailing==EmptyView {
    init(symbol:String,title:String,subtitle:String="",verbatimTitle:Bool=false) {
        self.init(symbol:symbol,title:title,subtitle:subtitle,verbatimTitle:verbatimTitle) { EmptyView() }
    }
}
