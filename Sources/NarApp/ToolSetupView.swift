import AppKit
import SwiftUI
import NarCore

@MainActor struct ToolSetupView: View {
    @StateObject private var model: ToolSetupModel
    let onDone: () -> Void
    init(model: ToolSetupModel, onDone: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: model); self.onDone = onDone
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NarPageHeading(title: "Set up tools", subtitle: "Download these once to convert more file types. No account needed.")
                    group("Media tools", symbol: "film", ready: model.status.mediaReady,
                          detail: "Convert audio and video, preview media, and download from links. About 180 MB.",
                          button: "Download media tools", id: "SetupMedia", action: { model.install(.media) })
                    group("Office tools", symbol: "doc.text", ready: model.status.officeReady,
                          detail: "Convert Office documents. About 285 MB to download, about 1 GB installed.",
                          button: "Download office tools", id: "SetupOffice", action: { model.install(.office) })
                    GroupBox { NarplayerSetupRow().padding(10).frame(maxWidth: .infinity, alignment: .leading) }
                    Link("Versions and licenses", destination: URL(string: "https://github.com/antalaga/nar/blob/nar-custom/docs/dependencies.md")!).font(.callout)
                }.padding(28)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                LText(model.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("SetupStatus")
                if model.working {
                    if let value = model.fraction { ProgressView(value: value) }
                    else { ProgressView().controlSize(.small) }
                }
                HStack {
                    if model.working {
                        Button("Cancel setup", action: model.cancel).accessibilityIdentifier("SetupCancel").keyboardShortcut(.cancelAction)
                    }
                    Spacer()
                    Button(model.status.ready ? "Done" : "Download missing tools") {
                        if model.status.ready { onDone() } else { model.install() }
                    }.buttonStyle(NarButtonStyle(.primary)).disabled(model.working)
                        .accessibilityIdentifier("SetupContinue").keyboardShortcut(.defaultAction)
                }
            }.padding(24)
        }.frame(minWidth: 590, minHeight: 560).background(NarPalette.canvas).tint(.nar).buttonStyle(NarButtonStyle())
            .onAppear { model.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }
    private func group(_ title: String, symbol: String, ready: Bool, detail: String, button: String, id: String, action: @escaping () -> Void) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Label(LocalizedStringKey(title), systemImage: symbol).font(.headline)
                LText(detail).font(.callout).foregroundStyle(.secondary)
                if ready {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(NarPalette.forest).accessibilityIdentifier(id + "Ready")
                } else {
                    Button(action: action) { LText(button) }.disabled(model.working).accessibilityIdentifier(id)
                }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
extension Notification.Name {
    static let showToolSetup = Notification.Name("NarShowToolSetup")
    static let toolSetupChanged = Notification.Name("NarToolSetupChanged")
}
