import AppKit
import SwiftUI
import NarCore

struct WelcomeView:View {
    let onDone:()->Void
    let onClose:()->Void
    @AppStorage("appLanguage") private var language="en"
    private var toolsReady:Bool { ExternalToolSetup.status.ready }
    private var converterItems: [WheelItem] {
        ["PNG", "WEBP", "HEIC", "TIFF", "AVIF", "PDF"].map { WheelItem(title: $0) }
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Button(action:onClose) { Image(systemName:"xmark").font(.system(size:11,weight:.semibold)) }.buttonStyle(NarButtonStyle(.quiet,compact:true)).accessibilityLabel("Close welcome").keyboardShortcut(.cancelAction)
                ZStack { WindowDragRegion();Text("WELCOME").font(.system(size:10,weight:.bold,design:.rounded)).tracking(1.5).foregroundStyle(.secondary).allowsHitTesting(false) }
                Button("Skip",action:onClose).buttonStyle(NarButtonStyle(.quiet,compact:true))
            }.padding(.horizontal,22).padding(.top,15)
            HStack(spacing:30) {
                ZStack {
                    Circle().fill(NarPalette.sand).frame(width:280,height:280)
                    WelcomeWheelPreview(mode:.convert,items:converterItems)
                        .frame(width:300,height:300).allowsHitTesting(false).accessibilityHidden(true)
                }.frame(width:310,height:330)
                VStack(alignment:.leading,spacing:16) {
                    NarPill(title:"WELCOME",symbol:"sparkle")
                    LText("Drag. Hold. Choose.").font(.system(size:33,weight:.bold,design:.rounded)).tracking(-1).fixedSize(horizontal:false,vertical:true)
                    LText("Drag files from Finder. Hold a key to open the wheel you want.").font(.system(size:13)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    VStack(alignment:.leading,spacing:10) {
                        modeRow("⇧","Shift","Convert to another format")
                        modeRow("⌘","Command","Edit, compress, read text")
                        modeRow("⌃","Control","Copy, move, share, terminal")
                    }
                    Label("Conversion and editing happen on this Mac",systemImage:"lock.shield").font(.system(size:11,weight:.medium)).foregroundStyle(NarPalette.forest)
                }.frame(width:310,alignment:.leading)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:10) {
                LText("Change everything later in Settings. Show this again in Settings › About.").font(.system(size:11)).foregroundStyle(.secondary)
                Spacer()
                Button(toolsReady ? "Start":"Set up tools") { onDone() }.buttonStyle(NarButtonStyle(.primary)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal,32).padding(.bottom,26)
        }.frame(width:760,height:520).background(NarPalette.canvas).clipShape(RoundedRectangle(cornerRadius:28,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:28).strokeBorder(NarPalette.border))
            .tint(.nar)
    }
    private func modeRow(_ symbol:String,_ key:String,_ detail:String)->some View {
        HStack(spacing:10) {
            Text(verbatim:symbol).font(.system(size:16,weight:.semibold)).frame(width:28,height:28)
                .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            VStack(alignment:.leading,spacing:1) {
                Text(verbatim:key).font(.system(size:12,weight:.semibold))
                LText(detail).font(.system(size:11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct WelcomeWheelPreview: NSViewRepresentable {
    let mode: WheelMode
    let items: [WheelItem]
    func makeNSView(context: Context) -> WheelView {
        let view = WheelView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.setAccessibilityElement(false)
        return view
    }
    func updateNSView(_ view: WheelView, context: Context) {
        view.mode = mode
        view.items = items
        view.inputs = []
        view.onSelect = nil
        view.onCancel = nil
        view.onDragInputs = nil
        view.needsDisplay = true
    }
}
