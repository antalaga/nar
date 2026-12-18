import SwiftUI

/// The red close and yellow minimize buttons of a Mac window, for Nar's floating cards. Their marks always show,
/// because a card never becomes the key window and so cannot count on hover.
struct CardWindowButtons:View {
    var closeHelp="Close"
    let close:()->Void
    var minimize:(()->Void)?=nil
    var body:some View {
        HStack(spacing:8) {
            button("xmark",Color(red:1,green:0.373,blue:0.341),closeHelp,close)
            if let minimize { button("minus",Color(red:0.996,green:0.737,blue:0.18),"Hide until the task ends",minimize) }
        }
    }
    private func button(_ symbol:String,_ color:Color,_ help:String,_ action:@escaping()->Void)->some View {
        Button(action:action) {
            Circle().fill(color).overlay(Circle().strokeBorder(Color.black.opacity(0.14),lineWidth:0.5))
                .overlay(Image(systemName:symbol).font(.system(size:7,weight:.heavy)).foregroundStyle(Color.black.opacity(0.55)))
                .frame(width:12,height:12).contentShape(Circle().inset(by:-3))
        }.buttonStyle(.plain).help(L10n.text(help)).accessibilityLabel(L10n.text(help))
    }
}

extension View {
    /// One plain window background for every floating card.
    func narFloatingCard()->some View {
        background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:18,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(Color(nsColor:.separatorColor),lineWidth:1))
    }
}

/// Progress and error for the running job; editors and the progress toast show it.
struct JobProgressView:View {
    @ObservedObject var state:AppState
    /// Set in the floating card: hides it until the job ends.
    var onHide:(()->Void)?=nil
    var body:some View {
        VStack(spacing:10) {
            if state.working {
                VStack(alignment:.leading,spacing:12) {
                    // The floating card closes like a window: red stops the work, yellow sends the card away.
                    if let onHide { CardWindowButtons(closeHelp:"Stop and close",close:{ state.stopAll() },minimize:onHide) }
                    HStack(spacing:10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment:.leading,spacing:4) { Text(state.waiting.isEmpty ? L10n.text("Working…"):"\(L10n.text("Working…")) · \(state.waiting.count) \(L10n.text("waiting"))").font(.system(size:13,weight:.semibold,design:.rounded));LText(state.progressLabel).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if state.progressIsDeterminate { Text(Int(state.progress*100),format:.percent).font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(.secondary) }
                        if onHide != nil { Button("Activity") { state.onActivity?() }.buttonStyle(NarButtonStyle(.quiet,compact:true)) }
                        if onHide == nil { Button("Cancel") { state.token.cancel() }.buttonStyle(NarButtonStyle(.secondary,compact:true)) }
                    }
                    JobProgressBar(state:state)
                }.padding(.horizontal,17).padding(.top,onHide == nil ? 17:13).padding(.bottom,17).narFloatingCard().transition(.opacity.combined(with:.move(edge:.top)))
            }
            if let error=state.error {
                VStack(alignment:.leading,spacing:10) {
                    if onHide != nil,!state.working { CardWindowButtons(close:{ state.error=nil }) }
                    HStack(alignment:.top,spacing:10) {
                        Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                        VStack(alignment:.leading,spacing:4) { Text("Nar could not finish this task.").font(.system(size:12,weight:.semibold,design:.rounded));LText(error).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled) }
                        Spacer()
                        if let id = state.failedJobID, let job = state.activity.first(where: { $0.id == id }), !state.working {
                            if !job.replacements.isEmpty { Button("Undo") { state.undoJob(id) } }
                            if job.retry != nil { Button("Retry") { state.retryJob(id) } }
                        }
                        if onHide == nil || state.working { Button { state.error=nil } label:{Image(systemName:"xmark")}.buttonStyle(NarButtonStyle(.quiet,compact:true)).accessibilityLabel("Dismiss error") }
                    }
                }.padding(.horizontal,15).padding(.top,onHide == nil ? 15:13).padding(.bottom,15).narFloatingCard().transition(.opacity)
            }
        }.narAnimation(value:state.working).narAnimation(value:state.outputs.count).narAnimation(value:state.error != nil)
    }
}
