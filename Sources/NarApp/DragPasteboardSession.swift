import AppKit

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
