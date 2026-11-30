import AppKit
import SwiftUI
import ServiceManagement
import NarCore

struct WelcomeView:View {
    let onDone:()->Void
    let onClose:()->Void
    let onMinimize:()->Void
    /// The first page shown (the screen audit opens the last one).
    var startPage=0
    @State private var page=0
    @State private var folderAllowed=false
    @State private var folderError:String?
    @State private var launchAtLogin=false
    @State private var launchNeedsApproval=false
    @State private var launchError:String?
    private let names=["Welcome","Convert","Tools","File actions","Folders","Done"]
    @AppStorage("appLanguage") private var language="en"
    private var toolsReady:Bool { ExternalToolSetup.status.ready }
    private var titles:[String] { ["Convert and edit\nfiles on your Mac.","Convert files.","Edit files.","Move and share\nfiles.","Choose a folder.",toolsReady ? "You’re ready.":"Set up your tools."] }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Button(action:onClose) { Image(systemName:"xmark").font(.system(size:11,weight:.semibold)) }.buttonStyle(NarButtonStyle(.quiet,compact:true)).accessibilityLabel("Close welcome").keyboardShortcut(.cancelAction)
                ZStack { WindowDragRegion();Text("WELCOME").font(.system(size:10,weight:.bold,design:.rounded)).tracking(1.5).foregroundStyle(.secondary).allowsHitTesting(false) }
                Button("Skip tour",action:onDone).buttonStyle(NarButtonStyle(.quiet,compact:true))
            }.padding(.horizontal,22).padding(.top,15)
            HStack(spacing:28) {
                ZStack {
                    Circle().fill(page==4 ? NarPalette.sage:NarPalette.sand).frame(width:280,height:280)
                    if page==0 || page==5 { NarMark(size:170,happy:page==5).rotationEffect(.degrees(page==5 ? -6:0)) }
                    else if page==4 { Image(systemName:folderAllowed ? "folder.badge.checkmark":"folder.fill").font(.system(size:112,weight:.light)).foregroundStyle(NarPalette.forest).narAnimation(value:folderAllowed) }
                    else { WelcomeWheelPreview(mode:page==1 ? .convert:page==2 ? .tools:.actions,items:page==1 ? converterItems:page==2 ? toolItems:actionItems).frame(width:300,height:300).allowsHitTesting(false).accessibilityHidden(true) }
                }.frame(width:310,height:330).id("art-\(page)").transition(.opacity)
                VStack(alignment:.leading,spacing:17) {
                    NarPill(title:names[page].uppercased(),symbol:page==5 ? "checkmark":"sparkle",color:page==5 ? NarPalette.forest:.nar)
                    LText(titles[page]).font(.system(size:33,weight:.bold,design:.rounded)).tracking(-1).fixedSize(horizontal:false,vertical:true)
                    detail
                }.frame(width:310,alignment:.leading).id("copy-\(page)").transition(.opacity)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:10) {
                HStack(spacing:6) { ForEach(0..<6,id:\.self) { index in Button { page=index } label:{ Capsule().fill(page==index ? Color.nar:Color.secondary.opacity(0.22)).frame(width:page==index ? 23:6,height:6).frame(height:24) }.buttonStyle(.plain).accessibilityLabel("Step \(index+1) of 6: \(AppLocalization.text(names[index],language:language))").accessibilityAddTraits(page==index ? .isSelected:[]) } }
                Text("\(page+1) / 6").font(.system(size:10,design:.rounded)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if page>0 { Button("Back") { page-=1 }.buttonStyle(NarButtonStyle(.quiet)) }
                Button(action:page==5 ? onDone:next) { Label(page==5 ? (toolsReady ? "Get started":"Set up tools"):"Continue",systemImage:"arrow.right") }.buttonStyle(NarButtonStyle(.primary)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal,32).padding(.bottom,26)
        }.frame(width:760,height:520).background(NarPalette.canvas).clipShape(RoundedRectangle(cornerRadius:28,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:28).strokeBorder(NarPalette.border))
            .tint(.nar).narAnimation(value:page)
            .onAppear { if page != startPage { page=startPage };folderAllowed = !FolderAccessPreferences.grants().isEmpty;readLaunchStatus() }
            .onChange(of:page) { if $0==5 { readLaunchStatus() } }
    }
    @ViewBuilder private var detail:some View {
        switch page {
        case 0:
            Text("Nar works from Finder. While you drag files, hold a key or scroll, and a wheel shows what you can do. Keep scrolling to move to the next menu.").font(.system(size:13)).foregroundStyle(.secondary)
            Label("Your files stay on your Mac",systemImage:"lock.shield").font(.system(size:11,weight:.medium)).foregroundStyle(NarPalette.forest)
        case 1,2,3:
            Text(page==1 ? "While dragging files in Finder, hold Shift and drop them on the format you want. A converted photo takes the original’s place; the original goes to the Trash, and Undo brings it back.":page==2 ? "While dragging, hold Command for Edit Photo, Edit Video, Read Text, Compress and more. Save replaces the original; Save as Copy keeps it.":"While dragging, hold Control to copy, move, share, or open a terminal. Drag a web link to download its video or sound, or save the page as a PDF.").font(.system(size:13)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:9) { Text(page==1 ? "⇧":page==2 ? "⌘":"⌃").font(.system(size:22,weight:.semibold));Text(page==1 ? "Shift: convert":page==2 ? "Command: tools":"Control: file actions").font(.system(size:12,weight:.semibold,design:.rounded)) }.padding(13).background(NarPalette.surface,in:RoundedRectangle(cornerRadius:13))
        case 4:
            Text("Choose a folder you work in. Nar saves results next to the original files.").font(.system(size:13)).foregroundStyle(.secondary)
            Button(action:chooseFolder) { Label(folderAllowed ? "Folder access ready":"Choose a folder",systemImage:folderAllowed ? "checkmark":"folder.badge.plus") }.buttonStyle(NarButtonStyle())
            Text("Optional. You can change this in Settings.").font(.system(size:11)).foregroundStyle(.secondary)
            if let folderError { Text(folderError).font(.caption).foregroundStyle(.orange).lineLimit(2) }
        default:
            Text(toolsReady ? "Your tools are ready.":"Download the media and Office tools to convert more file types. You can also do this later in Settings.").font(.system(size:13)).foregroundStyle(.secondary)
            NarplayerSetupRow(compact:true)
            Toggle("Launch at login",isOn:Binding(get:{launchAtLogin},set:updateLaunch)).toggleStyle(.switch).font(.system(size:12))
            if launchNeedsApproval { Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(NarButtonStyle(.secondary,compact:true)) }
            if let launchError { Text(launchError).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            Text("Nar runs in the background, with no menu bar icon. Open Nar again to choose your color, the scroll order of the wheel, and your default apps.").font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private var converterItems: [WheelItem] {
        ["PNG", "WEBP", "HEIC", "TIFF", "AVIF", "BMP", "PDF"].map { WheelItem(title: $0) }
    }
    private var toolItems: [WheelItem] {
        [WheelItem(title: "COMPRESS", symbol: "arrow.down.right.and.arrow.up.left"),
         WheelItem(title: "METADATA", symbol: "tag"),
         WheelItem(title: "EDIT PHOTO", symbol: "slider.horizontal.3"),
         WheelItem(title: "READ TEXT", symbol: "text.viewfinder")]
    }
    private var actionItems: [WheelItem] {
        [WheelItem(title: "AIRDROP", symbol: "dot.radiowaves.left.and.right"),
         WheelItem(title: "FLOAT", symbol: "rectangle.on.rectangle"),
         WheelItem(title: "COPY", symbol: "doc.on.doc"),
         WheelItem(title: "MOVE", symbol: "folder"),
         WheelItem(title: "COPY PATH", symbol: "link"),
         WheelItem(title: "TERMINAL", symbol: "terminal")]
    }

    private func next() { page = min(5, page + 1) }

    private func chooseFolder() {
        let picker = NSOpenPanel()
        picker.title = L10n.text("Allow Home Folder Access")
        picker.message = L10n.text("Choose your home folder or a folder where you save files.")
        picker.prompt = L10n.text("Allow Access")
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try FolderAccessPreferences.add([url])
            folderAllowed = true
            folderError = nil
        } catch {
            folderError = error.localizedDescription
        }
    }

    private func readLaunchStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        launchNeedsApproval = status == .requiresApproval
    }

    private func updateLaunch(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            launchError = nil
        } catch {
            launchError = L10n.text("macOS did not change Login Items: ") + error.localizedDescription
        }
        readLaunchStatus()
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
