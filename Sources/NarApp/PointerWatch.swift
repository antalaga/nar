import AppKit

/// Watches the pointer only while the main mouse button is down, so Nar does nothing while the Mac is idle.
/// The file wheel and window arranging share it.
@MainActor final class PointerWatch {
    static let shared=PointerWatch()
    /// `point` is where the button went down. `prompt` is false when macOS delivered the click late.
    typealias Began=(_ point:NSPoint,_ prompt:Bool)->Void
    private var clients:[(id:Int,began:Began,tick:()->Void)]=[]
    private var nextID=0
    private var monitors:[Any]=[]
    private var timer:Timer?

    static var isDown:Bool { NSEvent.pressedMouseButtons & 1 != 0 || CGEventSource.buttonState(.combinedSessionState,button:.left) }

    func add(began:@escaping Began,tick:@escaping()->Void)->Int {
        if monitors.isEmpty {
            // Mouse clicks in other apps need no permission. Clicks in Nar's own windows reach only the local monitor.
            if let global=NSEvent.addGlobalMonitorForEvents(matching:.leftMouseDown,handler:{ [weak self] event in MainActor.assumeIsolated { self?.pressed(event) } }) { monitors.append(global) }
            if let local=NSEvent.addLocalMonitorForEvents(matching:.leftMouseDown,handler:{ [weak self] event in MainActor.assumeIsolated { self?.pressed(event) };return event }) { monitors.append(local) }
        }
        nextID += 1;clients.append((nextID,began,tick));return nextID
    }
    func remove(_ id:Int) {
        clients.removeAll { $0.id==id }
        if clients.isEmpty { monitors.forEach(NSEvent.removeMonitor);monitors=[];timer?.invalidate();timer=nil }
    }
    private func pressed(_ event:NSEvent) {
        // The last press ended between two looks: let everyone see the release first.
        if timer != nil { release() }
        let point=event.window.map { $0.convertPoint(toScreen:event.locationInWindow) } ?? event.locationInWindow
        let prompt=ProcessInfo.processInfo.systemUptime-event.timestamp<0.05
        clients.forEach { $0.began(point,prompt) }
        let timer=Timer(timeInterval:0.025,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(timer,forMode:.common);self.timer=timer
    }
    private(set) var down=false
    private func look() {
        down=Self.isDown
        if down { clients.forEach { $0.tick() } } else { release() }
    }
    private func release() {
        timer?.invalidate();timer=nil;down=false
        clients.forEach { $0.tick() }
    }
}
