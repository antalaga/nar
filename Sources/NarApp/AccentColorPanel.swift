import AppKit

/// Opens the macOS color panel for any app color. It lives outside the Settings view, so the panel
/// keeps working while the Settings screen redraws in the new color.
@MainActor final class AccentColorPanel:NSObject {
    static let shared=AccentColorPanel()
    private var pending:DispatchWorkItem?
    func show() {
        let panel=NSColorPanel.shared
        panel.showsAlpha=false;panel.isContinuous=true
        panel.color=NarAccent.color
        panel.setTarget(self);panel.setAction(#selector(changed(_:)))
        panel.makeKeyAndOrderFront(nil)
    }
    /// Saves the color a moment after the last change, so dragging in the panel stays smooth.
    @objc func changed(_ panel:NSColorPanel) {
        let hex=NarAccent.hex(of:panel.color)
        pending?.cancel()
        let work=DispatchWorkItem { UserDefaults.standard.set(hex,forKey:NarAccent.key) }
        pending=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:work)
    }
}
