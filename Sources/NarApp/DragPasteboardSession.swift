import AppKit

/// Tells a new drag from the contents that an older drag left on the drag pasteboard.
struct DragPasteboardSession {
    private var baseline:Int?
    /// A browser can publish its drag before Nar hears of a late click. Then the count from the last release is the one to compare with.
    mutating func began(changeCount:Int,prompt:Bool) { if prompt || baseline==nil { baseline=changeCount } }
    mutating func ended(changeCount:Int) { baseline=changeCount }
    func isFresh(changeCount:Int)->Bool { baseline != nil && changeCount != baseline }
}

/// What is being dragged, read once for each drag. Reading thousands of files takes many milliseconds.
struct DragContents {
    private var count = -1
    private var reads=0
    private(set) var urls:[URL]=[]
    private(set) var text:String?
    mutating func read(_ board:NSPasteboard,wantsText:Bool) {
        if board.changeCount != count { count=board.changeCount;reads=0;urls=[];text=nil }
        // Some apps add their data a moment after the drag starts, so an empty drag gets half a second.
        guard urls.isEmpty,text==nil,reads<20 else { return }
        reads += 1
        if wantsText { text=WebLinkPayload.selectedText(from:board) }
        if text==nil { urls=WebLinkPayload.urls(from:board) }
    }
}
