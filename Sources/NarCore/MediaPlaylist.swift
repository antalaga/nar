import Foundation

/// One file in the player, with the kind of view it opens in.
public struct PlayItem:Sendable,Equatable {
    public enum Kind:String,Sendable { case photo,video,audio }
    public let url:URL
    public let kind:Kind
    public init(url:URL,kind:Kind) { self.url=url;self.kind=kind }
}

/// Which items the arrows visit.
public enum PlayFilter:String,Sendable,CaseIterable {
    case all,photos,audio,videos
    public func allows(_ kind:PlayItem.Kind)->Bool {
        switch self { case .all:return true;case .photos:return kind == .photo;case .audio:return kind == .audio;case .videos:return kind == .video }
    }
}

/// The playlist search: every word must appear in one of the fields (the name, the folders, the tags).
/// Case and accents do not matter, so "istanbul" finds "İstanbul".
public enum PlaySearch {
    public static func fold(_ text:String)->String {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX")).replacingOccurrences(of:"ı",with:"i")
    }
    public static func matches(_ query:String,_ fields:[String])->Bool {
        let words=fold(query).split(whereSeparator:{ $0.isWhitespace })
        guard !words.isEmpty else { return true }
        let haystack=fold(fields.joined(separator:" "))
        return words.allSatisfy { haystack.contains($0) }
    }
    /// The file name with its type, and the two folders above it.
    public static func pathFields(_ url:URL)->[String] {
        let folders=url.deletingLastPathComponent().pathComponents.suffix(2)
        return [url.lastPathComponent]+folders
    }
}

public enum MediaPlaylist {
    /// Media files in the order given. A folder adds the media inside it (and its subfolders), sorted by name.
    /// Other files are left out. The video half of an iPhone Live Photo is left out when its photo is there.
    public static func items(from urls:[URL],limit:Int=5000)->[PlayItem] {
        var files:[URL]=[]
        for url in urls {
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,!["rtfd","pages"].contains(url.pathExtension.lowercased()) {
                let found=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles,.skipsPackageDescendants])?
                    .compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true } ?? []
                files += found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else { files.append(url) }
            if files.count>limit*2 { break }
        }
        var items=files.compactMap { url -> PlayItem? in
            switch FileCategory.detect(url) {
            case .image: return PlayItem(url:url,kind:.photo)
            case .video: return PlayItem(url:url,kind:.video)
            case .audio: return PlayItem(url:url,kind:.audio)
            default: return nil
            }
        }
        let photos=Set(items.filter { $0.kind == .photo }.map { $0.url.deletingPathExtension().path.lowercased() })
        items.removeAll { $0.kind == .video && $0.url.pathExtension.lowercased() == "mov" && photos.contains($0.url.deletingPathExtension().path.lowercased()) }
        return Array(items.prefix(limit))
    }
    public static func containsMedia(_ urls:[URL])->Bool {
        urls.contains { url in
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true { return true }
            return [.image,.video,.audio].contains(FileCategory.detect(url))
        }
    }
}

/// The arrows. In order, → goes to the next item and ← to the previous one. With Shuffle, → goes to a
/// random item not shown yet in this round, and ← walks back along the items actually shown; → then
/// follows the same path forward again before it picks new ones. Repeat wraps around (in order) or starts
/// a new round (shuffle); without it the arrows stop at the end.
public struct PlayNavigator:Sendable {
    public private(set) var items:[PlayItem]
    public private(set) var filter:PlayFilter = .all
    public private(set) var shuffle=false
    public var repeats=true
    public private(set) var current:Int?
    private var history:[Int]=[]
    private var position=0
    private var seen=Set<Int>()
    private var random:@Sendable (Int)->Int

    public init(items:[PlayItem],filter:PlayFilter = .all,shuffle:Bool=false,repeats:Bool=true,random:@escaping @Sendable (Int)->Int={ Int.random(in:0..<max(1,$0)) }) {
        self.items=items;self.filter=filter;self.shuffle=shuffle;self.repeats=repeats;self.random=random
        if visible.isEmpty { self.filter = .all }
        current=shuffle ? pickUnseen():visible.first
        restartHistory()
    }
    public var visible:[Int] { items.indices.filter { filter.allows(items[$0].kind) } }
    /// The filter choices worth showing: All plus each kind that is there. None when there is only one kind.
    public var filters:[PlayFilter] {
        let kinds=Set(items.map(\.kind))
        guard kinds.count>1 else { return [] }
        return [.all]+[PlayFilter.photos,.audio,.videos].filter { filter in kinds.contains { filter.allows($0) } }
    }
    public var item:PlayItem? { current.map { items[$0] } }
    /// The place of the current item among the visible ones, from 1, and their count.
    public var place:(index:Int,count:Int) { let list=visible;return ((current.flatMap { list.firstIndex(of:$0) } ?? 0)+1,list.count) }

    @discardableResult public mutating func next()->Bool {
        let list=visible
        guard let current,!list.isEmpty else { return false }
        if shuffle {
            if position<history.count-1 { position+=1;self.current=history[position];return true }
            if seen.count >= list.count { guard repeats,list.count>1 else { return false };seen=[current] }
            guard let pick=pickUnseen() else { return false }
            history.append(pick);position=history.count-1;seen.insert(pick);self.current=pick;return true
        }
        if let after=list.first(where:{ $0>current }) { self.current=after;return true }
        guard repeats,let first=list.first,first != current else { return false }
        self.current=first;return true
    }
    @discardableResult public mutating func previous()->Bool {
        let list=visible
        guard let current,!list.isEmpty else { return false }
        if shuffle {
            guard position>0 else { return false }
            position-=1;self.current=history[position];return true
        }
        if let before=list.last(where:{ $0<current }) { self.current=before;return true }
        guard repeats,let last=list.last,last != current else { return false }
        self.current=last;return true
    }
    public mutating func setShuffle(_ on:Bool) { shuffle=on;restartHistory() }
    public mutating func setFilter(_ next:PlayFilter) {
        guard next != filter,items.contains(where:{ next.allows($0.kind) }) else { return }
        filter=next
        if let current,next.allows(items[current].kind) { restartHistory();return }
        let list=visible
        current=shuffle ? list[random(list.count)]:(list.first { $0>(current ?? -1) } ?? list.first)
        restartHistory()
    }
    /// Adds items at the end. Files already in the list are not added again. Returns how many were added.
    @discardableResult public mutating func append(_ new:[PlayItem])->Int {
        var known=Set(items.map(\.url.standardizedFileURL))
        let fresh=new.filter { known.insert($0.url.standardizedFileURL).inserted }
        items+=fresh
        if current == nil { current=visible.first;restartHistory() }
        return fresh.count
    }
    /// Takes items out of the list (the files stay). When the current item goes, the next one in the list
    /// becomes current (or the one before, at the end). Returns true when the current item changed.
    @discardableResult public mutating func remove(_ indices:Set<Int>)->Bool {
        let gone=indices.filter { items.indices.contains($0) }
        guard !gone.isEmpty else { return false }
        let old=current
        let lostCurrent=old.map { gone.contains($0) } ?? false
        // The item to land on, in old numbers: the next kept visible one, else the last kept visible one before.
        var landing=old
        if lostCurrent,let old {
            let kept=visible.filter { !gone.contains($0) }
            landing=kept.first { $0>old } ?? kept.last { $0<old }
        }
        func shifted(_ index:Int)->Int { index-gone.filter { $0<index }.count }
        items=items.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        if !items.contains(where:{ filter.allows($0.kind) }) { filter = .all }
        current=landing.map(shifted) ?? visible.first
        history=history.filter { !gone.contains($0) }.map(shifted)
        seen=Set(seen.filter { !gone.contains($0) }.map(shifted))
        if let current,let at=history.firstIndex(of:current) { position=at } else { restartHistory() }
        return lostCurrent
    }
    public mutating func jump(to index:Int) { guard items.indices.contains(index) else { return };current=index;restartHistory() }

    private mutating func restartHistory() { history=current.map { [$0] } ?? [];position=0;seen=Set(history) }
    private func pickUnseen()->Int? {
        let pool=visible.filter { !seen.contains($0) && $0 != current }
        guard !pool.isEmpty else { return visible.first }
        return pool[random(pool.count)]
    }
}
