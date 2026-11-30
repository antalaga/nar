import SwiftUI

/// Progress and error for the running job; editors and the progress toast show it.
struct JobProgressView:View {
    @ObservedObject var state:AppState
    /// Set in the floating card: hides it until the job ends.
    var onHide:(()->Void)?=nil
    var body:some View {
        VStack(spacing:10) {
            if state.working {
                VStack(alignment:.leading,spacing:12) {
                    HStack(spacing:10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment:.leading,spacing:4) { Text("Working…").font(.system(size:13,weight:.semibold,design:.rounded));LText(state.progressLabel).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if state.progressIsDeterminate { Text(Int(state.progress*100),format:.percent).font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(.secondary) }
                        if let onHide { Button { onHide() } label:{ Image(systemName:"chevron.down") }.buttonStyle(NarButtonStyle(.quiet,compact:true)).help(L10n.text("Hide until the task ends")).accessibilityLabel(L10n.text("Hide")) }
                        Button("Cancel") { state.token.cancel() }.buttonStyle(NarButtonStyle(.secondary,compact:true))
                    }
                    JobProgressBar(state:state)
                }.padding(17).narCard(radius:18).transition(.opacity.combined(with:.move(edge:.top)))
            }
            if let error=state.error {
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                    VStack(alignment:.leading,spacing:4) { Text("Nar could not finish this task.").font(.system(size:12,weight:.semibold,design:.rounded));LText(error).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled) }
                    Spacer();Button { state.error=nil } label:{Image(systemName:"xmark")}.buttonStyle(NarButtonStyle(.quiet,compact:true)).accessibilityLabel("Dismiss error")
                }.padding(15).background(Color.orange.opacity(0.07)).background(NarPalette.canvas).clipShape(RoundedRectangle(cornerRadius:17)).transition(.opacity)
            }
        }.narAnimation(value:state.working).narAnimation(value:state.outputs.count).narAnimation(value:state.error != nil)
    }
}
