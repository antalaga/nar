import AppKit
import SwiftUI
import NarCore
import ServiceManagement
import Carbon
import Combine
import ApplicationServices

extension Notification.Name {
    static let checkForUpdates=Notification.Name("NarCheckForUpdates")
    static let menuBarIconChanged=Notification.Name("NarMenuBarIconChanged")
}

@main
enum NarApplication {
    @MainActor static func main() {
        if CommandLine.arguments.count>1,["convert","tool","inspect","catalog","dependencies","hash"].contains(CommandLine.arguments[1]) { exit(NarCommandLine.run()) }
        let app=NSApplication.shared
        if CommandLine.arguments.contains("--ui-audit") {
            do {
                let runner=UIAudit(options:try UIAuditOptions(arguments:CommandLine.arguments))
                app.delegate=runner;app.setActivationPolicy(.accessory)
                withExtendedLifetime(runner){app.run()}
            }catch {fputs(error.localizedDescription+"\n",stderr);exit(64)}
            return
        }
        if let index=CommandLine.arguments.firstIndex(of:"--range-accessibility-smoke"),CommandLine.arguments.count>index+1 {
            let runner=MediaRangeAccessibilitySmoke(output:URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true))
            app.delegate=runner;app.setActivationPolicy(.accessory)
            withExtendedLifetime(runner){app.run()};return
        }
        if let index=CommandLine.arguments.firstIndex(of:"--file-artwork-smoke"),CommandLine.arguments.count>index+1 {
            let runner=FileArtworkSmokeRunner(output:URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true))
            app.delegate=runner;app.setActivationPolicy(.accessory)
            withExtendedLifetime(runner){app.run()};return
        }
        if let index=CommandLine.arguments.firstIndex(of:"--float-smoke"),CommandLine.arguments.count>index+1 {
            let runner=FloatShelfSmoke(output:URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true));app.delegate=runner;app.setActivationPolicy(.accessory)
            withExtendedLifetime(runner){app.run()};return
        }
        if let index=CommandLine.arguments.firstIndex(of:"--tool-setup-smoke"),CommandLine.arguments.count>index+1 {
            let runner=ToolSetupSmoke(output:URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true));app.delegate=runner;app.setActivationPolicy(.accessory)
            withExtendedLifetime(runner){app.run()};return
        }
        if CommandLine.arguments.contains("--window-management-status") {
            let status:[String:Any]=["bundleIdentifier":Bundle.main.bundleIdentifier ?? "", "displayName":Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "", "accessibilityTrusted":AXIsProcessTrusted()]
            if let data=try? JSONSerialization.data(withJSONObject:status,options:[.sortedKeys]),let text=String(data:data,encoding:.utf8) { print(text) }
            return
        }
        if let index=CommandLine.arguments.firstIndex(of:"--window-management-smoke"),CommandLine.arguments.count>index+2,
           let managerPID=Int32(CommandLine.arguments[index+1]) {
            let runner=WindowManagementSmokeDelegate(managerPID:managerPID,output:URL(fileURLWithPath:CommandLine.arguments[index+2],isDirectory:true))
            app.delegate=runner;app.setActivationPolicy(.accessory)
            withExtendedLifetime(runner) { app.run() };return
        }
        if CommandLine.arguments.contains("--window-management-fixture") {
            let fixture=WindowManagementFixtureDelegate();app.delegate=fixture;app.setActivationPolicy(.accessory)
            withExtendedLifetime(fixture) { app.run() };return
        }
        let delegate=AppDelegate()
        app.delegate=delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor private final class FileArtworkSmokeRunner:NSObject,NSApplicationDelegate {
    let output:URL
    init(output:URL){self.output=output}
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task {
            do {
                let report=try await FileArtworkSmoke.run(output:output)
                print("FILE_ARTWORK PASS \(report["passed"] ?? 0)");exit(0)
            }catch{fputs(error.localizedDescription+"\n",stderr);exit(1)}
        }
    }
}

/// An explicit test-only invocation supplies a disposable, resizable cross-process target.
@MainActor private final class WindowManagementFixtureDelegate:NSObject,NSApplicationDelegate {
    private var window:NSWindow?
    func applicationDidFinishLaunching(_ notification:Notification) {
        let w=NSWindow(contentRect:NSRect(x:220,y:200,width:620,height:420),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        let key=CommandLine.arguments.firstIndex(of:"--minimum-window-width")
        let minimum=key.flatMap{$0+1<CommandLine.arguments.count ? Double(CommandLine.arguments[$0+1]):nil} ?? 160
        w.title="Nar Window Layout Fixture";w.minSize=NSSize(width:min(1200,max(160,minimum)),height:120);w.isReleasedWhenClosed=false
        let label=NSTextField(labelWithString:"Nar window arrangement test fixture")
        label.font=NSFont.systemFont(ofSize:20,weight:.medium);label.frame=NSRect(x:26,y:300,width:560,height:40)
        w.contentView?.addSubview(label);w.makeKeyAndOrderFront(nil);window=w
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { true }
}

/// Keeps the open Settings tab in app state so the window and the audit share it.
struct SettingsRoot:View {
    @ObservedObject var state:AppState
    var body:some View { SettingsView(state:state,section:$state.settingsSection) }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let state=AppState()
    private let updateChecker=UpdateChecker.shared
    private var updateMenuItem:NSMenuItem?
    private var updateObservations=Set<AnyCancellable>()
    var settings:NSWindow?
    private var statusItem:NSStatusItem?
    var downloadWindow:NSWindow?
    private let progressToast=ProgressToastController()
    var toolSetupWorking=false
    lazy var downloadModel=WebDownloadModel(state:state)
    private var downloadHotKey:EventHotKeyRef?
    private var downloadHotKeyHandler:EventHandlerRef?
    private let successToast=SuccessToastController()
    var monitor:DragMonitor!
    var wheel:WheelController!
    var windowManagement:WindowManagementController!
    private var terminationSignal:DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification:Notification) {
        // kill, launchctl and the shutdown command send SIGTERM. Its default action would end Nar mid-job,
        // leaving the job's tools running and its hidden staging folder in the output folder.
        let source=DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        source.setEventHandler { [weak self] in self?.terminateAfterStoppingWork() }
        // An empty handler, not SIG_IGN: tools inherit an ignored SIGTERM and Cancel could no longer stop them.
        source.resume();signal(SIGTERM) { _ in };terminationSignal=source
    }
    private func terminateAfterStoppingWork() {
        // A cancelled job stops its tools and removes its staging folder before it stops working.
        // The request stays pending meanwhile, and no new job or tool setup starts while it does.
        if state.termination.request(working:state.working || toolSetupWorking,cancel:{ if state.working { state.token.cancel() };state.toolSetup.cancel() }) { terminateIfWorkStopped() }
    }
    private func terminateIfWorkStopped() {
        guard state.termination.canTerminate(working:state.working || toolSetupWorking) else { return }
        NarQuit.allowed=true
        NSApp.terminate(nil)
        // Only reached when the quit was refused. SIGTERM must still end Nar, so take its default action.
        ProcessRunner.terminateAll();signal(SIGTERM,SIG_DFL);raise(SIGTERM)
    }

    func applicationDidFinishLaunching(_ notification:Notification) {
        NarAppearance.apply()
        UserDefaults.standard.register(defaults:["enabled":true,"reveal":true,"sound":true,"wheelScale":1.0,"windowManagementEnabled":false,"automaticUpdateCheck":true,"showMenuBarIcon":false])
        // Settings left behind by removed switches would otherwise apply with no way to change them.
        for key in ["reduceAnimations","hiddenStatusMenuItems","history","hasCompletedWelcome"] { UserDefaults.standard.removeObject(forKey:key) }
        // The wheel color setting became the app color. Keep a color picked before.
        if UserDefaults.standard.string(forKey:NarAccent.key) == nil,let old=UserDefaults.standard.string(forKey:"wheelColor"),
           let hex=["nar":"#ED665E","ocean":"#4085ED","forest":"#3DA86B","violet":"#8F66E6","amber":"#F59E2E","graphite":"#6B7079"][old] {
            UserDefaults.standard.set(hex,forKey:NarAccent.key);UserDefaults.standard.removeObject(forKey:"wheelColor")
        }
        let mainMenu=NSMenu();let appMenu=NSMenu()
        // Nar's only window is Settings; the wheel does the work.
        appMenu.addItem(withTitle:"Settings…",action:#selector(showSettings),keyEquivalent:",")
        appMenu.addItem(withTitle:Self.undoTitle,action:#selector(undoLastSave),keyEquivalent:"")
        appMenu.addItem(.separator());appMenu.addItem(withTitle:"Quit Nar",action:#selector(quit),keyEquivalent:"q")
        for item in appMenu.items { item.target=self };let appItem=NSMenuItem();appItem.submenu=appMenu;mainMenu.addItem(appItem)
        let edit=NSMenu(title:"Edit")
        for (title,key,selector) in [("Undo","z","undo:"),("Redo","Z","redo:"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] { edit.addItem(withTitle:title,action:Selector(selector),keyEquivalent:key) }
        let editItem=NSMenuItem(title:"Edit",action:nil,keyEquivalent:"");editItem.submenu=edit;mainMenu.addItem(editItem);NSApp.mainMenu=mainMenu
        let windowMenu=NSMenu(title:"Window");windowMenu.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w");let windowItem=NSMenuItem(title:"Window",action:nil,keyEquivalent:"");windowItem.submenu=windowMenu;mainMenu.addItem(windowItem);NSApp.windowsMenu=windowMenu
        L10n.localize(mainMenu)
        updateChecker.$available.receive(on:RunLoop.main).sink { [weak self] _ in self?.updateStatusItem() }.store(in:&updateObservations)
        NotificationCenter.default.publisher(for:.menuBarIconChanged).sink { [weak self] _ in self?.applyMenuBarIconSetting() }.store(in:&updateObservations)
        applyMenuBarIconSetting()
        NotificationCenter.default.publisher(for:.narLanguageChanged).sink { _ in L10n.localize(NSApp.mainMenu);L10n.updateWindowTitles() }.store(in:&updateObservations)
        // The value is published before it is stored, so look again once the job has really stopped.
        state.$working.filter { !$0 }.receive(on:DispatchQueue.main).sink { [weak self] _ in self?.terminateIfWorkStopped() }.store(in:&updateObservations)
        for name in [NSApplication.didResignActiveNotification,NSApplication.didBecomeActiveNotification,NSWindow.didMiniaturizeNotification,NSWindow.willCloseNotification] {
            NotificationCenter.default.publisher(for:name).sink { [weak self] _ in
                DispatchQueue.main.async { self?.showProgress() }
            }.store(in:&updateObservations)
        }
        // Nar shows in the Dock while one of its windows is open, so the windows are easy to find and close.
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didBecomeMainNotification,NSWindow.willCloseNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.publisher(for:name).sink { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { self?.updateDockPresence() }
            }.store(in:&updateObservations)
        }
        // The Dock icon shows how far the job is.
        state.$working.removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] working in
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { self?.updateDockPresence() }
            if !working { NSApp.dockTile.badgeLabel=nil }
        }.store(in:&updateObservations)
        state.$progress.combineLatest(state.$working).throttle(for:.milliseconds(500),scheduler:DispatchQueue.main,latest:true).sink { [weak self] progress,working in
            guard let self,working else { return }
            NSApp.dockTile.badgeLabel=self.state.progressIsDeterminate ? "\(Int((progress*100).rounded()))%":"…"
        }.store(in:&updateObservations)
        wheel=WheelController(state:state)
        monitor=DragMonitor(onEnd:{ [weak self] in self?.wheel.endDrag() }) { [weak self] urls,point in self?.wheel.show(inputs:urls,group:nil,at:point) }
        monitor.isOnWheel = { [weak self] point in self?.wheel.covers(point) == true }
        monitor.onScroll = { [weak self] step in self?.wheel.wheel?.openNextGroup(step) }
        monitor.onText = { [weak self] text,point in self?.wheel.showText(text,at:point) }
        state.onTextAction = { action,text in TextActionWindow.show(text:text,action:action) }
        windowManagement=WindowManagementController(fileWheelIsVisible:{ [weak self] in self?.wheel.panel?.isVisible == true })
        windowManagement.onNotice = { message in
            let alert=NSAlert();alert.messageText=L10n.text("Window arrangement");alert.informativeText=L10n.text(message)
            alert.addButton(withTitle:L10n.text("OK"));alert.runModal()
        }
        state.onOpenWheel = { [weak self] in self?.wheel.show(inputs:self?.state.inputs ?? [],group:.change,at:NSEvent.mouseLocation,keyboard:true) }
        state.onWebDownload = { [weak self] url,mode in self?.showWebDownload(url,mode:mode) }
        registerDownloadShortcut()
        state.toolSetup.canStart={ [weak self] in self?.state.termination.allowsNewWork ?? true }
        state.toolSetup.onWorkingChange={ [weak self] working in guard let self else{return};self.toolSetupWorking=working;if !working { DispatchQueue.main.async { [weak self] in self?.terminateIfWorkStopped() } } }
        state.onShowTool = { [weak self] tool in self?.showTool(tool) }
        state.onChat = { [weak self] urls in self?.showChat(urls) }
        state.onInfo = { [weak self] urls in self?.showInfo(urls) }
        state.onEPUBOptions = { [weak self] in guard let self else { return };let window=self.makeToolWindow(title:"Convert to EPUB",size:NSSize(width:540,height:470),view:EPUBOptionsView(state:self.state,inputs:self.state.inputs));self.state.retainToolWindow(window);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true) }
        state.$settingsSection.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.showProgress()
        }.store(in: &updateObservations)
        state.onJobError = { [weak self] in
            guard let self else { return }
            self.progressToast.reveal(state: self.state)
        }
        state.onJobStarted = { [weak self] in
            guard let self else { return }
            // A waiting job keeps the last result and its Undo on screen, above the progress card.
            if !self.state.startingWaitingJob { self.successToast.dismiss() }
            self.showProgress();self.successToast.move(above:self.progressToast.panel)
        }
        state.onSuccess = { [weak self] notice in
            guard let self else { return }
            // Something done while a job runs, such as Copy Path, keeps the progress card.
            if !self.state.working { self.progressToast.dismiss() }
            self.successToast.show(notice);if self.state.working { self.successToast.move(above:self.progressToast.panel) }
        }
        // macOS does not always flag a Login Item launch, so a start within minutes of boot counts as one too.
        let loginLaunch=(NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword:keyAELaunchedAsLogInItem)?.booleanValue ?? false) || ProcessInfo.processInfo.systemUptime<600
        silentLaunchDeadline=loginLaunch ? Date().addingTimeInterval(20):nil
        updateChecker.onNewVersion={ [weak self] release in
            // Never on top of another app: the message waits until Nar is in front.
            guard let self else { return }
            if NSApp.isActive { self.presentUpdate(release) } else { self.pendingUpdate=release }
        }
        NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,let release=self.pendingUpdate else { return }
                self.pendingUpdate=nil;self.presentUpdate(release)
            }
        }.store(in:&updateObservations)
        updateChecker.start()
        NotificationCenter.default.publisher(for:.checkForUpdates).sink { [weak self] _ in self?.checkForUpdates() }.store(in:&updateObservations)
        if !loginLaunch,!CommandLine.arguments.contains("--background") { showSettings() }
        // Self-test for the Settings window size: --settings-smoke OUT.txt
        if let index=CommandLine.arguments.firstIndex(of:"--settings-smoke"),index+1<CommandLine.arguments.count {
            let output=URL(fileURLWithPath:CommandLine.arguments[index+1])
            showSettings();state.settingsSection = .formats
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:1_500_000_000)
                let frame=settings?.frame ?? .zero,screen=settings?.screen?.visibleFrame ?? .zero
                try? Data("window \(Int(frame.width))x\(Int(frame.height)) screen \(Int(screen.width))x\(Int(screen.height)) fits \(screen.contains(frame))".utf8).write(to:output)
                NSApp.terminate(nil)
            }
        }
        // Self-test for Save page as PDF: --page-pdf-smoke URL OUT.pdf
        if let index=CommandLine.arguments.firstIndex(of:"--page-pdf-smoke"),index+2<CommandLine.arguments.count,let url=URL(string:CommandLine.arguments[index+1]) {
            let output=URL(fileURLWithPath:CommandLine.arguments[index+2])
            Task { @MainActor in
                do { let page=try await PagePDFRenderer.render(url);try page.data.write(to:output) }
                catch { try? Data("ERROR \(error)".utf8).write(to:output.appendingPathExtension("txt")) }
                NSApp.terminate(nil)
            }
        }
        // For checking an editor by hand: --open-tool TOOL FILE...
        if let index=CommandLine.arguments.firstIndex(of:"--open-tool"),index+2<CommandLine.arguments.count,let kind=ToolKind(rawValue:CommandLine.arguments[index+1]) {
            let files=CommandLine.arguments[(index+2)...].prefix { !$0.hasPrefix("--") }
            state.inputs=files.map{URL(fileURLWithPath:$0)};showTool(kind)
            if let smoke=CommandLine.arguments.firstIndex(of:"--video-smoke"),smoke+1<CommandLine.arguments.count {
                let output=URL(fileURLWithPath:CommandLine.arguments[smoke+1])
                Task { @MainActor in await VideoSmoke.run(output:output) }
            }
        }
        if let index=CommandLine.arguments.firstIndex(of:"--open"), index+1<CommandLine.arguments.count {
            state.inputs=CommandLine.arguments[(index+1)...].map{URL(fileURLWithPath:$0)};state.onOpenWheel?()
        }
    }
    /// Settings and other titled windows, and the tool windows (borderless panels such as Metadata), shown or
    /// minimized. A minimized window cannot become main, so that check applies only to shown ones.
    static func isOpenNarWindow(_ window:NSWindow)->Bool {
        guard window is ToolPanel || (window.styleMask.contains(.titled) && !(window is NSPanel)) else { return false }
        return window.isMiniaturized || (window.isVisible && window.canBecomeMain)
    }
    func updateDockPresence() {
        // A running job keeps Nar in the Dock too, so its progress is one click away even when the card is hidden.
        let hasWindow=NSApp.windows.contains(where:Self.isOpenNarWindow)
        let policy:NSApplication.ActivationPolicy=state.working || hasWindow ? .regular:.accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // A job alone does not take the person away from the app they work in.
        if hasWindow { NSApp.activate(ignoringOtherApps:true) }
    }
    /// Settings is Nar's one window. Opening Nar.app while it runs brings it up.
    var silentLaunchDeadline:Date?
    /// A new version found while the person was in another app.
    private var pendingUpdate:UpdateChecker.Release?
    @objc func showSettings() {
        if !state.working && state.error == nil { progressToast.dismiss() }
        if settings == nil { settings=makeWindow(title:"Nar Settings",size:NSSize(width:760,height:680),view:SettingsRoot(state:state)) }
        settings?.contentMinSize=NSSize(width:680,height:560)
        settings?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    @objc func showDownloadLink() { showWebDownload(WebLinkPayload.clipboardLink(),mode:.video) }
    func showWebDownload(_ url:URL?,mode:WebDownloadMode) {
        if downloadWindow == nil {
            downloadWindow=makeToolWindow(title:"Download from the web",size:NSSize(width:660,height:640),view:WebDownloadView(model:downloadModel,state:state))
            downloadWindow?.contentMinSize=NSSize(width:620,height:520)
        }
        downloadModel.open(url,mode:mode)
        downloadWindow?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    private func registerDownloadShortcut() {
        var event=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let context=Unmanaged.passUnretained(self).toOpaque()
        let installed=InstallEventHandler(GetApplicationEventTarget(),{ _,_,context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let delegate=Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in delegate.showDownloadLink() }
            return noErr
        },1,&event,context,&downloadHotKeyHandler)
        if installed==noErr {
            let identifier=EventHotKeyID(signature:0x54474E44,id:1)
            state.webShortcutAvailable=RegisterEventHotKey(UInt32(kVK_ANSI_D),UInt32(controlKey|shiftKey),identifier,GetApplicationEventTarget(),0,&downloadHotKey)==noErr
        }
        downloadModel.shortcutAvailable=state.webShortcutAvailable
    }
    func applicationWillTerminate(_ notification:Notification) {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem);self.statusItem=nil }
        windowManagement?.stop()
        // Previews and file inspection don't block quitting; their ffmpeg/ffprobe must not outlive Nar.
        ProcessRunner.terminateAll()
        if let downloadHotKey { UnregisterEventHotKey(downloadHotKey) }
        if let downloadHotKeyHandler { RemoveEventHandler(downloadHotKeyHandler) }
    }
    /// The menu-bar icon is optional and off by default.
    private func applyMenuBarIconSetting() {
        let show=UserDefaults.standard.object(forKey:"showMenuBarIcon") as? Bool ?? false
        if show { installStatusItem() } else { removeStatusItem() }
    }
    private func installStatusItem() {
        guard statusItem == nil else { updateStatusItem();return }
        let status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image=NarArtwork.menuIcon()
        let statusMenu=NSMenu()
        let settingsItem=NSMenuItem(title:L10n.text("Settings…"),action:#selector(showSettings),keyEquivalent:"");settingsItem.target=self;statusMenu.addItem(settingsItem)
        let undoItem=NSMenuItem(title:L10n.text(Self.undoTitle),action:#selector(undoLastSave),keyEquivalent:"");undoItem.target=self;statusMenu.insertItem(undoItem,at:0)
        let checkItem=NSMenuItem(title:L10n.text("Check for Updates…"),action:#selector(checkForUpdates),keyEquivalent:"");checkItem.target=self;statusMenu.addItem(checkItem);updateMenuItem=checkItem
        statusMenu.addItem(.separator())
        let quitItem=NSMenuItem(title:L10n.text("Quit Nar"),action:#selector(quit),keyEquivalent:"");quitItem.target=self;statusMenu.addItem(quitItem)
        status.menu=statusMenu;statusItem=status
        updateStatusItem()
    }
    private func removeStatusItem() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem);self.statusItem=nil }
        updateMenuItem=nil
    }
    @objc func checkForUpdates() {
        guard !updateChecker.checking else { return }
        Task {
            let result=await updateChecker.check()
            switch result {
            case .update(let release):self.presentUpdate(release)
            case .current(let version):
                let alert=NSAlert();alert.messageText=L10n.text("Nar is up to date.");alert.informativeText=L10n.text("You have version")+" "+version+"."
                alert.addButton(withTitle:L10n.text("OK"));alert.runModal()
            case .failed(let message):
                let alert=NSAlert();alert.messageText=L10n.text("Nar could not check for updates.")
                alert.informativeText=message+"\n\n"+L10n.text("Check your connection and try again.")
                alert.addButton(withTitle:L10n.text("OK"));alert.runModal()
            }
        }
    }
    private func presentUpdate(_ release:UpdateChecker.Release) {
        let alert=NSAlert();alert.messageText=L10n.text("Nar")+" "+release.version+" "+L10n.text("is available.")
        alert.informativeText=L10n.text("You have version")+" "+updateChecker.currentVersion+"."
        alert.addButton(withTitle:L10n.text("Download"));alert.addButton(withTitle:L10n.text("Later"))
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.url) }
        else { UserDefaults.standard.set(release.version,forKey:updateChecker.skippedKey) }
    }
    private func updateStatusItem() {
        guard let statusItem else { updateMenuItem=nil;return }
        statusItem.button?.image=NarArtwork.menuIcon(updateAvailable:updateChecker.available != nil)
        if let release=updateChecker.available { updateMenuItem?.title=L10n.text("Update to")+" "+release.version+"…" }
        else { updateMenuItem?.title=L10n.text("Check for Updates…") }
    }
    static let undoTitle="Undo Last Save"
    @objc func undoLastSave() { if let job=state.lastUndo { state.undoJob(job.id) } }
    @objc func quit() { NSApp.terminate(nil) }
    func showProgress() {
        guard state.working else {
            if state.error != nil && !state.waiting.isEmpty && progressToast.panel == nil {
                progressToast.reveal(state: state)
            }
            return
        }
        if NSApp.isActive && (state.toolWindows.contains(where:{$0.isVisible && !$0.isMiniaturized}) || downloadWindow?.isVisible == true) { progressToast.dismiss();return }
        progressToast.show(state:state)
    }
    /// Each Chat About This conversation has its own window. Closing it ends the chat.
    func showInfo(_ urls:[URL]) {
        guard !urls.isEmpty else { return }
        let title=urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) items"
        let window=makeToolWindow(title:"Metadata · \(title)",size:NSSize(width:480,height:640),view:FolderInfoView(urls:urls))
        window.minSize=NSSize(width:400,height:440)
        state.retainToolWindow(window);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func showChat(_ urls:[URL]) {
        guard !urls.isEmpty else { return }
        let model=ChatAboutModel(inputs:urls,state:state,openSettings:{ [weak self] in self?.showSettings();self?.state.settingsSection = .ai })
        let window=makeToolWindow(title:"Chat about \(model.title)",size:NSSize(width:640,height:740),view:ChatAboutView(model:model))
        window.minSize=NSSize(width:480,height:480)
        state.retainToolWindow(window);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func showTool(_ kind:ToolKind) {
        progressToast.dismiss()
        if kind == .readQRCode {
            let window=makeToolWindow(title:kind.title,size:NSSize(width:1120,height:740),view:TextReaderView(inputs:state.inputs,onSuccess:{ [weak self] in self?.state.reportSuccess($0) }))
            state.retainToolWindow(window);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);return
        }
        let view=ToolEditor(state:state,tool:kind)
        let kind=ToolEditor.editorTool(for:kind,inputs:state.inputs).tool
        let preview=[ToolKind.editImage,.editVideo,.editAudio,.annotateImage,.cropImage,.frameImage,.redactImage,.createCollage,.cropVideo,.trimVideo,.changeVideoSpeed,.splitVideo,.videoSnapshots,.redactVideo,.trimAudio,.normalizeAudio,.audioChannels,.redactAudio,.audioToVideo].contains(kind)
        // Compress shows a preview pane for images only.
        let compressImage=kind == .compress && state.inputs.count == 1 && state.inputs.first.map{FileCategory.detect($0) == .image} == true
        let window=makeToolWindow(title:FeatureCatalog.toolNames[kind] ?? kind.title,size:NSSize(width:preview || compressImage ? 1000:kind == .organizePDF ? 780:600,height:kind == .compress && !compressImage ? 630:760),view:view)
        state.retainToolWindow(window);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        if let web=urls.first(where:{!$0.isFileURL}),let valid=try? WebDownloadEngine.link(web.absoluteString) { showWebDownload(valid,mode:.video) }
        else { state.inputs=urls;state.onOpenWheel?() }
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        // Never terminate a conversion before it has committed its results.
        if state.working || toolSetupWorking { NarQuit.allowed=false;return .terminateCancel }
        // Quit from the Dock or ⌘Q closes Nar's windows; Nar keeps running for the wheel.
        // Only About › Quit Nar, a logout or shutdown, a signal, or a self-test really quits.
        if NarQuit.allowed || NarQuit.systemIsQuitting || NarQuit.selfTest { return .terminateNow }
        closeAllWindows();return .terminateCancel
    }
    /// Closes every Nar window and Float. The menu bar item, the wheel and the drag watcher stay.
    func closeAllWindows() {
        for shelf in state.floatShelves { shelf.close() }
        for window in NSApp.windows where Self.isOpenNarWindow(window) { window.close() }
    }
    /// A Dock click brings Nar's open windows forward. Settings opens only when no Nar window is open.
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        let open=NSApp.windows.filter(Self.isOpenNarWindow)
        // A job in progress: show its card again.
        if state.working { progressToast.reveal(state:state) }
        // The system sends a reopen right after a silent start at login. Do not open Settings for it.
        if let deadline=silentLaunchDeadline,Date()<deadline,open.isEmpty { return false }
        guard !open.isEmpty else { if !state.working { showSettings() };return false }
        for window in open { if window.isMiniaturized { window.deminiaturize(nil) } else { window.orderFront(nil) } }
        (open.first { $0.isKeyWindow } ?? open.last)?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        return false
    }
    func makeWindow<V:View>(title:String,size:NSSize,view:V)->NSWindow {
        let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        L10n.windowTitle(window,source:title);window.titleVisibility = .hidden;window.titlebarAppearsTransparent=true;window.isReleasedWhenClosed=false
        // The window keeps its own size; long content scrolls inside it instead of pushing the window off the screen.
        let hosting=NSHostingView(rootView:view.tint(Color.nar).narLanguage());hosting.sizingOptions=[]
        window.contentView=hosting;window.center();fitToScreen(window);return window
    }
    func makeToolWindow<V:View>(title:String,size:NSSize,view:V)->NSWindow {
        let window=ToolPanel(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless,.closable,.resizable],backing:.buffered,defer:false)
        // Listed in the Dock menu and the Window menu, so an open tool is easy to find.
        window.isExcludedFromWindowsMenu=false
        L10n.windowTitle(window,source:title);window.isReleasedWhenClosed=false;window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=true;window.isMovableByWindowBackground=false;window.hidesOnDeactivate=false
        let hosting=NSHostingView(rootView:view.tint(Color.nar).narLanguage());hosting.wantsLayer=true;hosting.layer?.cornerRadius=24;hosting.layer?.masksToBounds=true;window.contentView=hosting;window.center();fitToScreen(window);return window
    }
    private func fitToScreen(_ window:NSWindow) {
        guard let visible=(window.screen ?? NSScreen.main)?.visibleFrame.insetBy(dx:16,dy:16) else { return }
        let size=NSSize(width:min(window.frame.width,visible.width),height:min(window.frame.height,visible.height))
        window.setFrame(NSRect(x:visible.midX-size.width/2,y:visible.midY-size.height/2,width:size.width,height:size.height),display:false)
    }
}
extension AppDelegate:NSMenuItemValidation {
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        if menuItem.action == #selector(checkForUpdates) { return !updateChecker.checking }
        if menuItem.action == #selector(undoLastSave) {
            let changes=state.lastUndo?.replacements ?? []
            menuItem.title=changes.count == 1 ? "Undo Save of “\(changes[0].original.lastPathComponent)”":changes.isEmpty ? Self.undoTitle:"Undo Save of \(changes.count) Files"
            return !changes.isEmpty
        }
        if menuItem.action == #selector(quit) { return !state.working && !toolSetupWorking }
        return true
    }
}
final class ToolPanel:NSPanel {
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { true }
    override func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem)->Bool {
        item.action == #selector(performClose(_:)) ? styleMask.contains(.closable):super.validateUserInterfaceItem(item)
    }
}

/// Whether a quit request really ends Nar. See AppDelegate.applicationShouldTerminate.
@MainActor enum NarQuit {
    /// Set by About › Quit Nar (and the SIGTERM handler) right before it quits.
    static var allowed=false
    /// Self-test and audit runs end themselves with terminate.
    static let selfTest=CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") && $0 != "--background" }
    /// A logout, restart or shutdown sends its quit with a reason; the Dock's Quit does not.
    static var systemIsQuitting:Bool {
        guard let event=NSAppleEventManager.shared().currentAppleEvent,event.eventClass == kCoreEventClass,event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword:kAEQuitReason) != nil
    }
    static func quit() { allowed=true;NSApp.terminate(nil) }
}
