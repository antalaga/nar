import AppKit
import SwiftUI

struct SuccessNotice {
    var title:String
    var detail:String
    var files:[URL]=[]
    /// File names stay verbatim; counts and result copy in the detail line are UI copy.
    var detailIsFileName=false
    /// Shows an Undo button and keeps the toast up longer.
    var undo:(@MainActor ()->Void)?=nil

    static func filesReady(_ files:[URL])->SuccessNotice {
        SuccessNotice(title:files.isEmpty ? "Done.":"Done. \(files.count) file\(files.count == 1 ? " is":"s are") ready.",
                      detail:files.first?.lastPathComponent ?? "Your task is complete.",files:files,detailIsFileName:!files.isEmpty)
    }
    static func action(_ title:String,files:[URL])->SuccessNotice {
        SuccessNotice(title:title,detail:files.count == 1 ? files[0].lastPathComponent:"\(files.count) files",files:files,detailIsFileName:files.count == 1)
    }
}

@MainActor final class SuccessToastController {
    private(set) var panel:NSPanel?
    private var dismissal:Task<Void,Never>?
    static let visibleDuration:TimeInterval=3
    /// Long enough to read the line and reach Undo.
    static let undoDuration:TimeInterval=7
    static let fadeDuration:TimeInterval=0.28

    func show(_ notice:SuccessNotice) {
        dismiss()
        let screen=NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let size=NSSize(width:min(560,visible.width-32),height:88)
        let frame=NSRect(x:visible.midX-size.width/2,y:visible.minY+28,width:size.width,height:size.height)
        let toast=SuccessToastPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        toast.title="Nar — Complete"
        toast.isReleasedWhenClosed=false
        toast.isOpaque=false
        toast.backgroundColor = .clear
        toast.hasShadow=true
        toast.level = .floating
        toast.isFloatingPanel=true
        toast.hidesOnDeactivate=false
        toast.animationBehavior = .none
        toast.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        toast.contentView=NSHostingView(rootView:SuccessToastView(notice:notice,dismiss:{ [weak self] in self?.dismiss() }).tint(Color.nar).narLanguage())
        panel=toast
        let shownAt=ProcessInfo.processInfo.systemUptime
        toast.orderFrontRegardless()
        NSAccessibility.post(element:toast,notification:.announcementRequested,userInfo:[.announcement:notice.title,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
        let duration=notice.undo == nil ? Self.visibleDuration:Self.undoDuration
        dismissal=Task { @MainActor [weak self,weak toast] in
            let remaining=max(0,duration-(ProcessInfo.processInfo.systemUptime-shownAt))
            do { try await Task.sleep(nanoseconds:UInt64(remaining*1_000_000_000)) }
            catch { return }
            // It stays while the pointer is on it, and a moment longer.
            while let toast,toast.frame.contains(NSEvent.mouseLocation) {
                do { try await Task.sleep(nanoseconds:1_500_000_000) } catch { return }
            }
            guard !Task.isCancelled,let self,let toast,self.panel === toast else { return }
            self.fadeOut(toast)
        }
    }

    /// Makes room for the progress card, which uses the same spot.
    func move(above other:NSWindow?) {
        guard let panel,let other,panel.frame.intersects(other.frame) else { return }
        panel.setFrameOrigin(NSPoint(x:panel.frame.minX,y:other.frame.maxY+8))
    }

    func dismiss() {
        dismissal?.cancel();dismissal=nil
        panel?.orderOut(nil);panel?.close();panel=nil
    }

    private func fadeOut(_ toast:NSPanel) {
        guard NarMotion.enabled else { dismiss();return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration=Self.fadeDuration
            context.timingFunction=CAMediaTimingFunction(name:.easeOut)
            toast.animator().alphaValue=0
        } completionHandler:{ [weak self,weak toast] in
            Task { @MainActor in
                guard let self,let toast,self.panel === toast else { return }
                self.dismiss()
            }
        }
    }
}

private final class SuccessToastPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

struct SuccessToastView:View {
    let notice:SuccessNotice
    var dismiss:()->Void = {}
    var body:some View {
        HStack(spacing:13) {
            NarCheck()
            VStack(alignment:.leading,spacing:5) {
                LText(notice.title).font(.system(size:13,weight:.semibold,design:.rounded)).lineLimit(2)
                Group { if notice.detailIsFileName { Text(notice.detail) } else { LText(notice.detail) } }.font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if let undo=notice.undo {
                Button("Undo") { dismiss();undo() }.buttonStyle(NarButtonStyle(.quiet,compact:true))
            }
            if !notice.files.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(notice.files) }
                    .buttonStyle(NarButtonStyle(.secondary,compact:true))
            }
        }.padding(.horizontal,18).frame(maxWidth:.infinity,maxHeight:.infinity)
            .narFloatingCard()
            .overlay(alignment:.topLeading) { CardWindowButtons(close:dismiss).padding(9) }
    }
}
