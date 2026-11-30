import AppKit
import SwiftUI
import Combine
import NarCore

/// The same chrome-free card hosts every local conversion/tool and web job.
@MainActor final class ProgressToastController {
    private(set) var panel:NSPanel?
    private var observation:AnyCancellable?
    /// Hidden by the person: stays hidden until the job ends.
    private var hidden=false
    private var hiddenObservation:AnyCancellable?
    private static let originKey="progressCardOrigin"

    func show(state:AppState) {
        guard panel == nil,!hidden else { return }
        let screen=NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let width=min(560,visible.width-32)
        var frame=NSRect(x:visible.midX-width/2,y:visible.minY+28,width:width,height:104)
        // Where the person last put the card, if that place is still on a screen.
        if let saved=UserDefaults.standard.string(forKey:Self.originKey).map(NSPointFromString),
           NSScreen.screens.contains(where:{ $0.visibleFrame.contains(NSRect(origin:saved,size:frame.size)) }) { frame.origin=saved }
        let toast=ProgressToastPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        toast.title="Nar — Progress"
        toast.isReleasedWhenClosed=false;toast.isOpaque=false;toast.backgroundColor = .clear
        toast.hasShadow=true;toast.level = .floating;toast.isFloatingPanel=true
        toast.hidesOnDeactivate=false;toast.animationBehavior = .none
        toast.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        let content=ZStack(alignment:.top) {
            JobProgressView(state:state,onHide:{ [weak self] in self?.hide(state:state) })
            // A strip along the top edge moves the card.
            ZStack { WindowDragRegion();Capsule().fill(Color.secondary.opacity(0.35)).frame(width:36,height:4).allowsHitTesting(false) }.frame(height:14).help(L10n.text("Drag to move"))
        }
        let host=NSHostingView(rootView:content.frame(maxWidth:.infinity,maxHeight:.infinity).tint(Color.nar).narLanguage())
        host.wantsLayer=true;host.layer?.cornerRadius=18;host.layer?.masksToBounds=true
        toast.contentView=host;panel=toast;toast.orderFrontRegardless()
        observation=state.$working.combineLatest(state.$error).receive(on:RunLoop.main).sink { [weak self,weak toast] working,error in
            guard let self,let toast,self.panel === toast else { return }
            if !working && error == nil { self.dismiss();return }
            var resized=toast.frame;resized.size.height=error == nil ? 104:140
            toast.setFrame(resized,display:true)
        }
    }
    /// Shows the card again after the person hid it.
    func reveal(state:AppState) { hidden=false;hiddenObservation=nil;if panel == nil { show(state:state) } else { panel?.orderFrontRegardless() } }
    func hide(state:AppState) {
        hidden=true;dismiss()
        hiddenObservation=state.$working.filter { !$0 }.first().receive(on:RunLoop.main).sink { [weak self] _ in self?.hidden=false;self?.hiddenObservation=nil }
    }
    func dismiss() {
        observation?.cancel();observation=nil
        if let panel { UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin),forKey:Self.originKey) }
        let old=panel;panel=nil;old?.orderOut(nil);old?.close()
    }
}

private final class ProgressToastPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

struct JobProgressBar:View {
    @ObservedObject var state:AppState
    @AppStorage("appLanguage") private var language="en"
    var body:some View {
        if state.progressIsDeterminate {
            GeometryReader { proxy in
                ZStack(alignment:.leading) {
                    Capsule().fill(NarPalette.inset)
                    Capsule().fill(LinearGradient(colors:[.nar,NarPalette.goldEnd],startPoint:.leading,endPoint:.trailing))
                        .frame(width:max(0,proxy.size.width*state.progress))
                }
            }.frame(height:5).narAnimation(value:state.progress)
                .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(state.progress*100)) percent")
        } else {
            // The native indeterminate indicator respects Reduce Motion and never
            // invents a percentage for an opaque PDFKit/Office/archive operation.
            ProgressView().progressViewStyle(.linear).frame(height:5)
                .accessibilityLabel("In progress").accessibilityValue(AppLocalization.text(state.progressLabel,language:language))
        }
    }
}
